// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Jan Gehring
//
// This file is part of Pangea. See the LICENSE file for details.

import Foundation

/// Catalog of tools the research assistant may use (opt-in per tool). Kept
/// deliberately narrow for safety — no arbitrary shell/command execution.
enum ResearchTools {
    struct Info: Identifiable, Sendable {
        let id: String
        let title: String
        let subtitle: String
    }

    static let catalog: [Info] = [
        .init(
            id: "http_request",
            title: String(localized: "HTTP requests (GET/HEAD)"),
            subtitle: String(localized: "Lets the AI check URLs — e.g. API status/existence or whether a GitHub PR is merged (like curl).")
        )
    ]

    /// OpenAI-compatible tool definitions for the enabled tools.
    static func definitions(enabled: Set<String>) -> [[String: Any]] {
        catalog.compactMap { enabled.contains($0.id) ? definition(for: $0.id) : nil }
    }

    /// Executes a tool call by name; returns a JSON string result.
    static func run(name: String, arguments: String) async -> String {
        switch name {
        case "http_request": return await HTTPRequestTool.run(arguments)
        default: return #"{"error":"unknown tool"}"#
        }
    }

    private static func definition(for id: String) -> [String: Any]? {
        switch id {
        case "http_request":
            return [
                "type": "function",
                "function": [
                    "name": "http_request",
                    "description": "Performs an HTTP GET/HEAD request and returns the HTTP status code "
                        + "(and, for GET, a truncated body). Use it to check whether an endpoint "
                        + "exists or, e.g., whether a GitHub PR is merged (204 = yes, 404 = no).",
                    "parameters": [
                        "type": "object",
                        "properties": [
                            "method": ["type": "string", "enum": ["GET", "HEAD"]],
                            "url": ["type": "string", "description": "Full http(s) URL"],
                            "headers": ["type": "object", "description": "Optional HTTP headers"]
                        ],
                        "required": ["url"]
                    ]
                ]
            ]
        default:
            return nil
        }
    }
}

/// Safe, constrained HTTP tool: only GET/HEAD over http(s), blocks internal/
/// loopback hosts (basic SSRF guard), truncates the body.
enum HTTPRequestTool {
    static func run(_ argumentsJSON: String) async -> String {
        guard let data = argumentsJSON.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let urlString = object["url"] as? String,
              let url = URL(string: urlString),
              let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else {
            return errorJSON("Invalid or missing URL")
        }
        guard isAllowedHost(url.host) else {
            return errorJSON("Host not allowed (local/internal blocked)")
        }
        let method = ((object["method"] as? String) ?? "GET").uppercased()
        guard method == "GET" || method == "HEAD" else {
            return errorJSON("Only GET/HEAD allowed")
        }

        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = 15
        request.setValue("Pangea-Research", forHTTPHeaderField: "User-Agent")
        if let headers = object["headers"] as? [String: Any] {
            for (key, value) in headers {
                if let stringValue = value as? String { request.setValue(stringValue, forHTTPHeaderField: key) }
            }
        }

        do {
            let (body, response) = try await URLSession.shared.data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? -1
            var result: [String: Any] = ["status": status, "ok": (200..<300).contains(status)]
            if method == "GET" {
                result["body"] = String(decoding: body.prefix(2000), as: UTF8.self)
                if body.count > 2000 { result["truncated"] = true }
            }
            if let out = try? JSONSerialization.data(withJSONObject: result),
               let string = String(data: out, encoding: .utf8) {
                return string
            }
            return #"{"status":\#(status)}"#
        } catch {
            return errorJSON(error.localizedDescription)
        }
    }

    /// Blocks loopback / link-local / private hosts to reduce SSRF risk.
    static func isAllowedHost(_ host: String?) -> Bool {
        guard let host = host?.lowercased(), !host.isEmpty else { return false }
        if host == "localhost" || host.hasSuffix(".local") { return false }
        if host == "0.0.0.0" || host == "::1" { return false }
        if host.hasPrefix("127.") || host.hasPrefix("169.254.")
            || host.hasPrefix("10.") || host.hasPrefix("192.168.") { return false }
        if host.hasPrefix("172.") {
            let parts = host.split(separator: ".")
            if parts.count >= 2, let second = Int(parts[1]), (16...31).contains(second) { return false }
        }
        return true
    }

    private static func errorJSON(_ message: String) -> String {
        let data = (try? JSONSerialization.data(withJSONObject: ["error": message])) ?? Data()
        return String(data: data, encoding: .utf8) ?? #"{"error":"unknown"}"#
    }
}
