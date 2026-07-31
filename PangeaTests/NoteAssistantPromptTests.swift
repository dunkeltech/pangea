// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Jan Gehring
//
// This file is part of Pangea. See the LICENSE file for details.

import XCTest
@testable import Pangea

final class NoteAssistantPromptTests: XCTestCase {
    func testSystemMessageEmbedsNoteAndHistoryFollows() {
        let history: [OpenRouterClient.ChatMessage] = [
            .init(role: "user", content: "Please research the currency"),
            .init(role: "assistant", content: "Klar…"),
            .init(role: "user", content: "und Modul X?")
        ]
        let messages = NoteAssistantPrompt.messages(noteContent: "Pangea 0.2 release notes", history: history)

        XCTAssertEqual(messages.first?.role, "system")
        XCTAssertTrue(messages.first?.content.contains("Pangea 0.2 release notes") ?? false)
        XCTAssertEqual(messages.count, 4)
        XCTAssertEqual(messages.dropFirst().map(\.role), ["user", "assistant", "user"])
        XCTAssertEqual(messages.last?.content, "und Modul X?")
    }

    func testEmptyNoteStatesSo() {
        let messages = NoteAssistantPrompt.messages(noteContent: "   ", history: [])
        XCTAssertTrue(messages.first?.content.contains("(empty)") ?? false)
    }

    func testGeneralPromptHasNoNoteBlock() {
        let messages = NoteAssistantPrompt.messages(noteContent: nil, history: [])
        XCTAssertEqual(messages.first?.role, "system")
        XCTAssertFalse(messages.first?.content.contains("Note:") ?? true)
    }

    func testNoteScopedPromptHasNoteBlock() {
        let messages = NoteAssistantPrompt.messages(noteContent: "Mein Inhalt", history: [])
        XCTAssertTrue(messages.first?.content.contains("Note:") ?? false)
        XCTAssertTrue(messages.first?.content.contains("Mein Inhalt") ?? false)
    }
}
