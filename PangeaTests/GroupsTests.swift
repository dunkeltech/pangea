// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Jan Gehring
//
// This file is part of Pangea. See the LICENSE file for details.

import XCTest
@testable import Pangea

/// Tests the pure group-visibility rule that drives showing/hiding note windows.
/// (SwiftData `ModelContainer` cannot be instantiated inside this XCTest host —
/// it traps — so persistence is exercised via the running app, not here.)
final class GroupsTests: XCTestCase {
    func testUngroupedNoteIsAlwaysVisible() {
        let note = Note(positionX: 0, positionY: 0)
        XCTAssertTrue(NoteVisibility.isVisible(note: note, groups: []))
    }

    func testNoteInVisibleGroupIsVisible() {
        let group = NoteGroup(name: "Sichtbar", isVisible: true)
        let note = Note(positionX: 0, positionY: 0)
        note.groupID = group.id
        XCTAssertTrue(NoteVisibility.isVisible(note: note, groups: [group]))
    }

    func testNoteInHiddenGroupIsHidden() {
        let group = NoteGroup(name: "Versteckt", isVisible: false)
        let note = Note(positionX: 0, positionY: 0)
        note.groupID = group.id
        XCTAssertFalse(NoteVisibility.isVisible(note: note, groups: [group]))
    }

    func testMissingGroupDefaultsToVisible() {
        let note = Note(positionX: 0, positionY: 0)
        note.groupID = UUID() // group no longer exists
        XCTAssertTrue(NoteVisibility.isVisible(note: note, groups: []))
    }

    func testHiddenNoteIsNeverVisible() {
        let note = Note(positionX: 0, positionY: 0)
        note.isHidden = true
        XCTAssertFalse(NoteVisibility.isVisible(note: note, groups: []))

        // Even in a visible group, a hidden note stays hidden.
        let group = NoteGroup(name: "Sichtbar", isVisible: true)
        note.groupID = group.id
        XCTAssertFalse(NoteVisibility.isVisible(note: note, groups: [group]))
    }

    func testWindowIDsToHideExcludesOnlyActiveID() {
        let active = UUID()
        let otherNote = UUID()
        let otherWhiteboard = UUID()

        let toHide = NoteVisibility.windowIDsToHide(
            from: [active, otherNote, otherWhiteboard],
            keeping: active
        )

        XCTAssertEqual(Set(toHide), [otherNote, otherWhiteboard])
        XCTAssertFalse(toHide.contains(active))
    }

    func testWindowIDsToHideReturnsEmptyWhenOnlyActiveExists() {
        let active = UUID()
        XCTAssertTrue(NoteVisibility.windowIDsToHide(from: [active], keeping: active).isEmpty)
    }
}
