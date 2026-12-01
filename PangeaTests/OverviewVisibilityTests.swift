// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Jan Gehring
//
// This file is part of Pangea. See the LICENSE file for details.

import XCTest
@testable import Pangea

final class OverviewVisibilityTests: XCTestCase {
    func testBeginAndEndRestoresInitiallyVisibleNotes() {
        var suppression = OverviewWindowSuppression()
        let a = UUID()
        let b = UUID()

        XCTAssertTrue(suppression.begin(visibleNoteIDs: [a, b]))
        XCTAssertTrue(suppression.isActive)
        // Repeated begin while active must not overwrite captured IDs.
        XCTAssertFalse(suppression.begin(visibleNoteIDs: []))

        let restored = suppression.end()
        XCTAssertFalse(suppression.isActive)
        XCTAssertEqual(restored, [a, b])
        XCTAssertTrue(suppression.end().isEmpty)
    }

    func testNewAndUnhiddenNotesInOverviewAreRestoredOnEnd() {
        var suppression = OverviewWindowSuppression()
        let existing = UUID()
        let createdInOverview = UUID()
        let unhiddenInOverview = UUID()

        suppression.begin(visibleNoteIDs: [existing])
        suppression.setEligible(true, for: createdInOverview)
        suppression.setEligible(true, for: unhiddenInOverview)

        XCTAssertEqual(suppression.end(), [existing, createdInOverview, unhiddenInOverview])
    }

    func testRevealHideDeleteAndGroupHideExcludeNoteFromRestore() {
        var suppression = OverviewWindowSuppression()
        let revealed = UUID()
        let hidden = UUID()
        let groupHidden = UUID()
        let kept = UUID()

        suppression.begin(visibleNoteIDs: [revealed, hidden, groupHidden, kept])
        suppression.clear(revealed)
        suppression.clear(hidden)
        suppression.setEligible(false, for: groupHidden)

        XCTAssertEqual(suppression.end(), [kept])
    }

    func testClearAllCancelsRestoreAfterExplicitHideAll() {
        var suppression = OverviewWindowSuppression()
        let a = UUID()
        suppression.begin(visibleNoteIDs: [a])
        suppression.clearAll()

        XCTAssertTrue(suppression.end().isEmpty)
    }

    func testSetEligibleIsIgnoredOutsideOverview() {
        var suppression = OverviewWindowSuppression()
        let a = UUID()
        suppression.setEligible(true, for: a)

        XCTAssertFalse(suppression.isActive)
        XCTAssertTrue(suppression.suppressedIDs.isEmpty)
    }
}
