// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Jan Gehring
//
// This file is part of Pangea. See the LICENSE file for details.

import Foundation

/// Builds the RAG prompt: relevant notes as context + the user's question.
enum PromptBuilder {
    static func build(question: String, context: [Note]) -> [OpenRouterClient.ChatMessage] {
        let joined = context.enumerated()
            .map { "[\($0.offset + 1)] \($0.element.content)" }
            .joined(separator: "\n\n")

        let system = """
        You are the assistant of the Pangea note app. Answer the user's question \
        based only on the following notes. If the answer isn't contained in the \
        notes, say so honestly and don't guess.

        Notes:
        \(joined.isEmpty ? "(no relevant notes found)" : joined)
        """

        return [
            .init(role: "system", content: system),
            .init(role: "user", content: question)
        ]
    }
}
