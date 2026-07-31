// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Jan Gehring
//
// This file is part of Pangea. See the LICENSE file for details.

import Foundation

enum OpenRouterError: Error, LocalizedError {
    case notConfigured
    /// `operation` names which request failed (Embedding vs. Chat) so the user
    /// knows which model field to fix.
    case api(operation: String, model: String, status: Int, message: String)

    var errorDescription: String? {
        switch self {
        case .notConfigured:
            return String(localized: "No OpenRouter API key configured.")
        case let .api(operation, model, status, message):
            return String(localized: "\(operation) request failed (HTTP \(status)) — model “\(model)”: \(message)")
        }
    }

    /// Extracts `error.message` from an OpenRouter error body, else the raw text.
    static func message(fromBody data: Data) -> String {
        if let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let error = object["error"] as? [String: Any],
           let message = error["message"] as? String {
            return message
        }
        return String(data: data, encoding: .utf8) ?? String(localized: "Unknown error")
    }
}

/// One event from the chat stream: a text delta, a tool-activity status line,
/// or final token usage.
enum ChatStreamEvent: Sendable {
    case delta(String)
    case status(String)
    case usage(promptTokens: Int, completionTokens: Int)
}

/// A tool the model asked to call (OpenAI-compatible function calling).
struct ToolCall: Sendable {
    let id: String
    let name: String
    let arguments: String
}

/// Result of a non-streaming chat completion (used for the tool-calling loop).
struct CompletionResult: Sendable {
    let content: String
    let toolCalls: [ToolCall]
    let promptTokens: Int?
    let completionTokens: Int?
}

/// Minimal OpenRouter (OpenAI-compatible) client: embeddings + streaming chat.
/// Stateless and `Sendable` so it can be used from any actor.
struct OpenRouterClient: Sendable {
    struct ChatMessage: Sendable, Codable {
        let role: String
        let content: String
    }

    private let apiKey: @Sendable () -> String?
    private let session: URLSession
    private let baseURL = URL(string: "https://openrouter.ai/api/v1")!

    init(
        apiKey: @escaping @Sendable () -> String? = { KeychainStore.apiKey() },
        session: URLSession = .shared
    ) {
        self.apiKey = apiKey
        self.session = session
    }

    // MARK: - Embeddings

    func embeddings(texts: [String], model: String) async throws -> [[Float]] {
        var request = try makeRequest(path: "embeddings")
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "model": model,
            "input": texts
        ])
        let (data, response) = try await sendWithRetry(request)
        try validate(response, data: data, operation: "Embedding", model: model)

        struct EmbeddingResponse: Decodable {
            struct Item: Decodable { let embedding: [Float]; let index: Int }
            let data: [Item]
        }
        let decoded = try JSONDecoder().decode(EmbeddingResponse.self, from: data)
        return decoded.data.sorted { $0.index < $1.index }.map(\.embedding)
    }

    // MARK: - Chat (streaming)

    func chatCompletionStream(messages: [ChatMessage], model: String, webSearch: Bool = false) -> AsyncThrowingStream<ChatStreamEvent, Error> {
        let raw = messages.map { ["role": $0.role, "content": $0.content] as [String: Any] }
        return chatCompletionStream(rawMessages: raw, model: model, webSearch: webSearch)
    }

    /// Streaming variant accepting raw message dicts (supports multimodal content
    /// parts for images/PDFs).
    func chatCompletionStream(rawMessages: [[String: Any]], model: String, webSearch: Bool = false) -> AsyncThrowingStream<ChatStreamEvent, Error> {
        var body: [String: Any] = [
            "model": model,
            "stream": true,
            "stream_options": ["include_usage": true],
            "messages": rawMessages
        ]
        if webSearch { body["plugins"] = [["id": "web"]] }
        let bodyData = (try? JSONSerialization.data(withJSONObject: body)) ?? Data()

        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    var request = try makeRequest(path: "chat/completions")
                    request.httpBody = bodyData
                    let (bytes, response) = try await session.bytes(for: request)
                    guard let http = response as? HTTPURLResponse else {
                        throw OpenRouterError.api(operation: "Chat", model: model, status: -1, message: String(localized: "No HTTP response"))
                    }
                    guard (200..<300).contains(http.statusCode) else {
                        // Non-2xx replies carry a JSON error body, not a stream — collect it.
                        var body = Data()
                        for try await byte in bytes { body.append(byte) }
                        throw OpenRouterError.api(
                            operation: "Chat",
                            model: model,
                            status: http.statusCode,
                            message: OpenRouterError.message(fromBody: body)
                        )
                    }
                    for try await line in bytes.lines {
                        if SSE.isDone(line) { break }
                        if let delta = SSE.contentDelta(fromLine: line) {
                            continuation.yield(.delta(delta))
                        }
                        if let usage = SSE.usage(fromLine: line) {
                            continuation.yield(.usage(promptTokens: usage.prompt, completionTokens: usage.completion))
                        }
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    // MARK: - Chat (non-streaming, for tool calling)

    /// Posts a fully-formed chat/completions body (caller includes model,
    /// messages, tools, plugins) and decodes content + any tool calls.
    func chatCompletion(bodyData: Data, model: String) async throws -> CompletionResult {
        var request = try makeRequest(path: "chat/completions")
        request.httpBody = bodyData
        let (data, response) = try await sendWithRetry(request)
        try validate(response, data: data, operation: "Chat", model: model)

        struct Response: Decodable {
            struct Choice: Decodable {
                struct Message: Decodable {
                    let content: String?
                    let tool_calls: [ToolCallDTO]?
                }
                let message: Message
            }
            struct ToolCallDTO: Decodable {
                struct Function: Decodable { let name: String; let arguments: String }
                let id: String
                let function: Function
            }
            struct Usage: Decodable { let prompt_tokens: Int?; let completion_tokens: Int? }
            let choices: [Choice]
            let usage: Usage?
        }
        let decoded = try JSONDecoder().decode(Response.self, from: data)
        let message = decoded.choices.first?.message
        let toolCalls = (message?.tool_calls ?? []).map {
            ToolCall(id: $0.id, name: $0.function.name, arguments: $0.function.arguments)
        }
        return CompletionResult(
            content: message?.content ?? "",
            toolCalls: toolCalls,
            promptTokens: decoded.usage?.prompt_tokens,
            completionTokens: decoded.usage?.completion_tokens
        )
    }

    // MARK: - Plumbing

    private func makeRequest(path: String) throws -> URLRequest {
        guard let key = apiKey(), !key.isEmpty else { throw OpenRouterError.notConfigured }
        var request = URLRequest(url: baseURL.appendingPathComponent(path))
        request.httpMethod = "POST"
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("https://dunkel.tech/pangea", forHTTPHeaderField: "HTTP-Referer")
        request.setValue("Pangea", forHTTPHeaderField: "X-Title")
        return request
    }

    private func sendWithRetry(_ request: URLRequest, maxRetries: Int = 3) async throws -> (Data, URLResponse) {
        var attempt = 0
        while true {
            let (data, response) = try await session.data(for: request)
            if let http = response as? HTTPURLResponse, http.statusCode == 429, attempt < maxRetries {
                attempt += 1
                let delay = BackoffPolicy.delay(attempt: attempt)
                try await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
                continue
            }
            return (data, response)
        }
    }

    private func validate(_ response: URLResponse, data: Data, operation: String, model: String) throws {
        guard let http = response as? HTTPURLResponse else {
            throw OpenRouterError.api(operation: operation, model: model, status: -1, message: String(localized: "No HTTP response"))
        }
        guard (200..<300).contains(http.statusCode) else {
            throw OpenRouterError.api(
                operation: operation,
                model: model,
                status: http.statusCode,
                message: OpenRouterError.message(fromBody: data)
            )
        }
    }
}

/// Exponential backoff with jitter for 429 responses (spec §5.4).
enum BackoffPolicy {
    static func delay(attempt: Int, base: Double = 0.5, jitter: ClosedRange<Double> = 0...0.5) -> Double {
        pow(2.0, Double(attempt)) * base + Double.random(in: jitter)
    }
}

/// Pure Server-Sent-Events parsing for the chat stream.
enum SSE {
    /// The payload after a leading `data:` marker, or nil for other lines.
    static func payload(of line: String) -> String? {
        guard line.hasPrefix("data:") else { return nil }
        return String(line.dropFirst("data:".count)).trimmingCharacters(in: .whitespaces)
    }

    static func isDone(_ line: String) -> Bool {
        payload(of: line) == "[DONE]"
    }

    /// Extracts `choices[0].delta.content` from an OpenAI-style stream chunk.
    static func contentDelta(fromLine line: String) -> String? {
        guard let payload = payload(of: line), payload != "[DONE]",
              let data = payload.data(using: .utf8) else { return nil }
        struct Chunk: Decodable {
            struct Choice: Decodable {
                struct Delta: Decodable { let content: String? }
                let delta: Delta
            }
            let choices: [Choice]
        }
        return (try? JSONDecoder().decode(Chunk.self, from: data))?.choices.first?.delta.content
    }

    /// Extracts token usage from the final stream chunk, if present.
    static func usage(fromLine line: String) -> (prompt: Int, completion: Int)? {
        guard let payload = payload(of: line), payload != "[DONE]",
              let data = payload.data(using: .utf8) else { return nil }
        struct Chunk: Decodable {
            struct Usage: Decodable { let prompt_tokens: Int?; let completion_tokens: Int? }
            let usage: Usage?
        }
        guard let usage = (try? JSONDecoder().decode(Chunk.self, from: data))?.usage,
              let prompt = usage.prompt_tokens, let completion = usage.completion_tokens else { return nil }
        return (prompt, completion)
    }
}
