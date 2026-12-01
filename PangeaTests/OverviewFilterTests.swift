// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Jan Gehring
//
// This file is part of Pangea. See the LICENSE file for details.

import XCTest
@testable import Pangea

final class OverviewFilterTests: XCTestCase {
    private func note(_ content: String, group: UUID? = nil, hidden: Bool = false) -> Note {
        let n = Note(content: content, positionX: 0, positionY: 0)
        n.groupID = group
        n.isHidden = hidden
        return n
    }

    func testAllScopeExcludesHiddenNotes() {
        let visible = note("sichtbar")
        let hidden = note("versteckt", hidden: true)
        let result = OverviewFilter.notes([visible, hidden], scope: .all, query: "", tags: [])
        XCTAssertEqual(result.map(\.content), ["sichtbar"])
    }

    func testAllScopeIncludesNotesInInvisibleGroup() {
        // Group visibility only declutters the desktop — the library still lists
        // the note (this is the #kubernetes-in-hidden-linux-group bug).
        let group = NoteGroup(name: "linux", isVisible: false)
        let inGroup = note("#kubernetes deployment", group: group.id)
        let result = OverviewFilter.notes([inGroup], scope: .all, query: "", tags: ["kubernetes"])
        XCTAssertEqual(result.map(\.content), ["#kubernetes deployment"])
    }

    func testHiddenScopeReturnsOnlyHidden() {
        let visible = note("sichtbar")
        let hidden = note("versteckt", hidden: true)
        let result = OverviewFilter.notes([visible, hidden], scope: .hidden, query: "", tags: [])
        XCTAssertEqual(result.map(\.content), ["versteckt"])
    }

    func testGroupScopeReturnsMembers() {
        let group = NoteGroup(name: "Projekt")
        let member = note("Mitglied", group: group.id)
        let other = note("anderer")
        let result = OverviewFilter.notes([member, other], scope: .group(group.id), query: "", tags: [])
        XCTAssertEqual(result.map(\.content), ["Mitglied"])
    }

    func testUngroupedScopeExcludesGroupedAndHidden() {
        let group = NoteGroup(name: "G")
        let grouped = note("gruppiert", group: group.id)
        let hidden = note("versteckt", hidden: true)
        let free = note("frei")
        let result = OverviewFilter.notes([grouped, hidden, free], scope: .ungrouped, query: "", tags: [])
        XCTAssertEqual(result.map(\.content), ["frei"])
    }

    func testTagFilterOrWithinScope() {
        let a = note("#a hello")
        let b = note("#b world")
        let c = note("#c nope")
        let result = OverviewFilter.notes([a, b, c], scope: .all, query: "", tags: ["a", "b"])
        XCTAssertEqual(Set(result.map(\.content)), ["#a hello", "#b world"])
    }

    func testTextQueryWithinScope() {
        let a = note("Milch kaufen")
        let b = note("Auto waschen")
        let result = OverviewFilter.notes([a, b], scope: .all, query: "milch", tags: [])
        XCTAssertEqual(result.map(\.content), ["Milch kaufen"])
    }

    func testNoFilterReturnsWholeScope() {
        let a = note("eins")
        let b = note("zwei")
        let result = OverviewFilter.notes([a, b], scope: .all, query: "  ", tags: [])
        XCTAssertEqual(result.count, 2)
    }

    func testTextQueryMatchesWhiteboardTitle() {
        let board = Note(content: "Empty whiteboard (no elements).", positionX: 0, positionY: 0, kind: .whiteboard)
        board.title = "Q4 Planning"
        let other = Note(content: "Empty whiteboard (no elements).", positionX: 0, positionY: 0, kind: .whiteboard)
        other.title = "Design"
        let result = OverviewFilter.notes([board, other], scope: .all, query: "plan", tags: [])
        XCTAssertEqual(result.map(\.title), ["Q4 Planning"])
    }
}
