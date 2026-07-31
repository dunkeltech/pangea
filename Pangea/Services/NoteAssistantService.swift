// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Jan Gehring
//
// This file is part of Pangea. See the LICENSE file for details.

import Foundation

/// One conversation turn, optionally carrying attachments (images/PDFs).
struct AssistantTurn {
    let role: String
    let text: String
    var attachments: [ChatAttachment] = []
}

/// Builds the message list for the note-scoped research assistant: a system
/// prompt embedding the note as context, followed by the conversation.
enum NoteAssistantPrompt {
    /// System prompt. `nil` note content → general research assistant (no note
    /// context); otherwise the note-scoped prompt.
    static func systemPrompt(noteContent: String?) -> String {
        guard let noteContent else {
            return """
            You are a research and thinking assistant. Help the user with \
            research, checking facts and currency, and developing plans. Answer \
            precisely and in structured Markdown. When you use web search, cite \
            the sources.
            """
        }
        let context = noteContent.trimmingCharacters(in: .whitespacesAndNewlines)
        return """
        You are a research and thinking assistant for a single note. The user \
        wants to research with you, check facts and currency, and develop plans \
        together. Use the following note as context and follow the user's \
        instructions. Answer precisely and in a structured way. When you use \
        web search, cite the sources.

        Note:
        \(context.isEmpty ? "(empty)" : context)
        """
    }

    /// Text-only convenience (used by tests).
    static func messages(
        noteContent: String?,
        history: [OpenRouterClient.ChatMessage]
    ) -> [OpenRouterClient.ChatMessage] {
        [.init(role: "system", content: systemPrompt(noteContent: noteContent))] + history
    }

    /// Raw message dicts including any attachments as multimodal content parts.
    static func rawMessages(noteContent: String?, turns: [AssistantTurn]) -> [[String: Any]] {
        var messages: [[String: Any]] = [["role": "system", "content": systemPrompt(noteContent: noteContent)]]
        for turn in turns {
            let attachments = turn.role == "user" ? turn.attachments : []
            messages.append(["role": turn.role, "content": ChatContent.userContent(text: turn.text, attachments: attachments)])
        }
        return messages
    }
}

/// Runs the note-scoped assistant conversation via OpenRouter (with optional
/// web search). Reuses the streaming chat client.
@MainActor
final class NoteAssistantService {
    private let settings: AISettings
    private let client: OpenRouterClient

    init(settings: AISettings, client: OpenRouterClient) {
        self.settings = settings
        self.client = client
    }

    private let maxToolIterations = 8
    private let maxTotalToolCalls = 30

    /// Chat models available in the picker.
    var chatModels: [String] { settings.chatModels }
    var defaultChatModel: String { settings.defaultChatModel }

    func respond(
        noteContent: String?,
        turns: [AssistantTurn],
        webSearch: Bool,
        model: String
    ) throws -> AsyncThrowingStream<ChatStreamEvent, Error> {
        guard settings.isEnabled else { throw AIError.disabled }
        let baseMessages = NoteAssistantPrompt.rawMessages(noteContent: noteContent, turns: turns)
        let toolDefs = ResearchTools.definitions(enabled: settings.enabledResearchTools)

        // No tools enabled → simple token streaming.
        if toolDefs.isEmpty {
            return client.chatCompletionStream(rawMessages: baseMessages, model: model, webSearch: webSearch)
        }

        // Tools enabled → agentic loop (non-streaming), surfacing tool activity.
        let client = self.client
        let maxIterations = maxToolIterations
        let maxTotalToolCalls = maxTotalToolCalls
        return AsyncThrowingStream { continuation in
            let task = Task { @MainActor in
                do {
                    var messages: [[String: Any]] = baseMessages
                    var producedAnswer = false
                    var totalToolCalls = 0

                    for iteration in 0..<maxIterations {
                        // Offer tools except on the final round (or once the tool
                        // budget is spent) so the model must produce a text answer.
                        let allowTools = iteration < maxIterations - 1 && totalToolCalls < maxTotalToolCalls

                        var body: [String: Any] = ["model": model, "messages": messages]
                        if allowTools { body["tools"] = toolDefs }
                        if webSearch { body["plugins"] = [["id": "web"]] }
                        let data = try JSONSerialization.data(withJSONObject: body)
                        let result = try await client.chatCompletion(bodyData: data, model: model)

                        if result.toolCalls.isEmpty {
                            let text = result.content.isEmpty
                                ? String(localized: "I couldn't produce a result. Please phrase the instruction more concretely.")
                                : result.content
                            continuation.yield(.delta(text))
                            if let p = result.promptTokens, let c = result.completionTokens {
                                continuation.yield(.usage(promptTokens: p, completionTokens: c))
                            }
                            producedAnswer = true
                            break
                        }

                        // Echo the assistant's tool calls, then run each and append results.
                        messages.append([
                            "role": "assistant",
                            "content": NSNull(),
                            "tool_calls": result.toolCalls.map {
                                ["id": $0.id, "type": "function",
                                 "function": ["name": $0.name, "arguments": $0.arguments]]
                            }
                        ])
                        for call in result.toolCalls {
                            totalToolCalls += 1
                            continuation.yield(.status(Self.requestStatus(call)))
                            let output = await ResearchTools.run(name: call.name, arguments: call.arguments)
                            continuation.yield(.status(Self.resultStatus(output)))
                            messages.append(["role": "tool", "tool_call_id": call.id, "content": output])
                        }
                    }

                    // Safety net: guarantee a final answer even if the loop ended
                    // while still requesting tools.
                    if !producedAnswer {
                        continuation.yield(.status(String(localized: "→ summarizing results …")))
                        let body: [String: Any] = ["model": model, "messages": messages]
                        let data = try JSONSerialization.data(withJSONObject: body)
                        let result = try await client.chatCompletion(bodyData: data, model: model)
                        let text = result.content.isEmpty
                            ? String(localized: "The research was stopped (too many steps). Please narrow the instruction.")
                            : result.content
                        continuation.yield(.delta(text))
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private static func requestStatus(_ call: ToolCall) -> String {
        if let data = call.arguments.data(using: .utf8),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let url = obj["url"] as? String {
            let method = (obj["method"] as? String) ?? "GET"
            return "🔧 \(method) \(url)"
        }
        return "🔧 \(call.name)"
    }

    private static func resultStatus(_ output: String) -> String {
        if let data = output.data(using: .utf8),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if let status = obj["status"] as? Int { return "→ Status \(status)" }
            if let error = obj["error"] as? String { return "→ Error: \(error)" }
        }
        return "→ done"
    }
}
