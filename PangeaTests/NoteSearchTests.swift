// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Jan Gehring
//
// This file is part of Pangea. See the LICENSE file for details.

import XCTest
@testable import Pangea

final class NoteSearchTests: XCTestCase {
    private func note(_ content: String) -> Note {
        Note(content: content, positionX: 0, positionY: 0)
    }

    func testEmptyQueryReturnsNothing() {
        let notes = [note("Milch kaufen")]
        XCTAssertTrue(NoteSearch.filter(notes, query: "   ").isEmpty)
    }

    func testCaseInsensitiveSubstringMatch() {
        let notes = [note("Milch kaufen"), note("Auto waschen"), note("MILCHreis")]
        let hits = NoteSearch.filter(notes, query: "milch")
        XCTAssertEqual(hits.count, 2)
    }

    func testSearchIncludesGroupedNotes() {
        // Group membership must not exclude a note from search.
        let grouped = note("Projekt Pangea")
        grouped.groupID = UUID()
        let hits = NoteSearch.filter([grouped], query: "pangea")
        XCTAssertEqual(hits.count, 1)
    }

    func testSnippetUsesFirstNonEmptyBehaviour() {
        XCTAssertEqual(NoteSearch.snippet(for: "Erste Zeile\nZweite"), "Erste Zeile")
        XCTAssertEqual(NoteSearch.snippet(for: "   "), "Empty note")
    }

    // MARK: - Tag filtering

    func testEmptyQueryAndNoTagsReturnsNothing() {
        let notes = [note("#a hello")]
        XCTAssertTrue(NoteSearch.filter(notes, query: "", tags: []).isEmpty)
    }

    func testFilterBySingleTag() {
        let a = note("Milch #einkauf")
        let b = note("Auto #werkstatt")
        let hits = NoteSearch.filter([a, b], query: "", tags: ["einkauf"])
        XCTAssertEqual(hits.map(\.content), ["Milch #einkauf"])
    }

    func testFilterByMultipleTagsIsOr() {
        let a = note("#a #b together")
        let b = note("#a only")
        let c = note("#c other")
        // OR: both a and b match (both contain #a); c does not.
        let hits = NoteSearch.filter([a, b, c], query: "", tags: ["a", "b"])
        XCTAssertEqual(hits.count, 2)
        XCTAssertFalse(hits.contains { $0.content == "#c other" })
    }

    func testTagAndQueryCombine() {
        let a = note("Milch kaufen #einkauf")
        let b = note("Brot kaufen #einkauf")
        let hits = NoteSearch.filter([a, b], query: "milch", tags: ["einkauf"])
        XCTAssertEqual(hits.map(\.content), ["Milch kaufen #einkauf"])
    }

    // MARK: - Whiteboard titles

    func testSearchMatchesWhiteboardTitle() {
        let board = Note(content: "Empty whiteboard (no elements).", positionX: 0, positionY: 0, kind: .whiteboard)
        board.title = "System Architecture"
        let hits = NoteSearch.filter([board], query: "arch")
        XCTAssertEqual(hits.count, 1)
    }

    func testDisplayTitleForWhiteboardsAndNotes() {
        let namedBoard = Note(content: "Empty whiteboard (no elements).", positionX: 0, positionY: 0, kind: .whiteboard)
        namedBoard.title = "  Roadmap  "
        XCTAssertEqual(NoteSearch.displayTitle(for: namedBoard), "Roadmap")

        let unnamedBoard = Note(content: "Empty whiteboard (no elements).", positionX: 0, positionY: 0, kind: .whiteboard)
        XCTAssertEqual(NoteSearch.displayTitle(for: unnamedBoard), "Whiteboard")

        let textNote = note("Erste Zeile\nZweite")
        XCTAssertEqual(NoteSearch.displayTitle(for: textNote), "Erste Zeile")
    }
}
