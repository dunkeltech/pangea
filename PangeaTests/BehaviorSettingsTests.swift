// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Jan Gehring
//
// This file is part of Pangea. See the LICENSE file for details.

import XCTest
@testable import Pangea

final class BehaviorSettingsTests: XCTestCase {
    private var suiteName: String!
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        suiteName = "tech.dunkel.pangea.tests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)!
    }

    override func tearDown() {
        UserDefaults.standard.removePersistentDomain(forName: suiteName)
        defaults = nil
        suiteName = nil
        super.tearDown()
    }

    @MainActor
    func testStartInOverviewDefaultsToFalse() {
        let settings = BehaviorSettings(defaults: defaults)
        XCTAssertFalse(settings.startInOverview)
    }

    @MainActor
    func testStartInOverviewPersistsInDefaults() {
        let settings = BehaviorSettings(defaults: defaults)
        settings.startInOverview = true

        let reloaded = BehaviorSettings(defaults: defaults)
        XCTAssertTrue(reloaded.startInOverview)
    }

    @MainActor
    func testStartInOverviewIsIsolatedPerDefaultsSuite() {
        let otherSuiteName = "tech.dunkel.pangea.tests.\(UUID().uuidString)"
        let otherDefaults = UserDefaults(suiteName: otherSuiteName)!
        defer { UserDefaults.standard.removePersistentDomain(forName: otherSuiteName) }

        let profileA = BehaviorSettings(defaults: defaults)
        profileA.startInOverview = true

        let profileB = BehaviorSettings(defaults: otherDefaults)
        XCTAssertFalse(profileB.startInOverview)
    }
}

final class OverviewWindowSuppressionTests: XCTestCase {
    func testDefaultModeRestoresInitialAndNewlyEligibleNotes() {
        let existing = UUID()
        let createdInOverview = UUID()
        var suppression = OverviewWindowSuppression()

        XCTAssertTrue(suppression.begin(visibleNoteIDs: [existing]))
        suppression.setEligible(true, for: createdInOverview)

        XCTAssertEqual(suppression.end(), [existing, createdInOverview])
    }

    func testStartInOverviewModeDoesNotEnrollNewNotesAutomatically() {
        let createdInOverview = UUID()
        var suppression = OverviewWindowSuppression()

        XCTAssertTrue(suppression.begin(visibleNoteIDs: [], enrollEligibleNotes: false))
        suppression.setEligible(true, for: createdInOverview)

        XCTAssertEqual(suppression.end(), [])
    }

    func testStartInOverviewModeStillRestoresPreviouslyVisibleAndForceEligibleNotes() {
        let previouslyVisible = UUID()
        let hiddenLater = UUID()
        let forced = UUID()
        let autoEnrolled = UUID()
        var suppression = OverviewWindowSuppression()

        XCTAssertTrue(suppression.begin(visibleNoteIDs: [previouslyVisible, hiddenLater], enrollEligibleNotes: false))
        suppression.setEligible(false, for: hiddenLater)
        suppression.setEligible(true, for: autoEnrolled)
        suppression.forceEligible(forced)

        XCTAssertEqual(suppression.end(), [previouslyVisible, forced])
    }
}
