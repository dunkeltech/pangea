// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Jan Gehring
//
// This file is part of Pangea. See the LICENSE file for details.

import SwiftUI
import XCTest
@testable import Pangea

final class OverviewLayoutStateTests: XCTestCase {
    func testVisibilityMapping() {
        XCTAssertEqual(OverviewLayoutState(sidebarVisible: true, contentListVisible: true).visibility, .all)
        XCTAssertEqual(OverviewLayoutState(sidebarVisible: false, contentListVisible: true).visibility, .doubleColumn)
        XCTAssertEqual(OverviewLayoutState(sidebarVisible: true, contentListVisible: false).visibility, .detailOnly)
        XCTAssertEqual(OverviewLayoutState(sidebarVisible: false, contentListVisible: false).visibility, .detailOnly)
    }

    func testToggleSidebarCyclesAllAndDoubleColumn() {
        var state = OverviewLayoutState()
        state.toggleSidebar()
        XCTAssertEqual(state.visibility, .doubleColumn)
        XCTAssertFalse(state.sidebarVisible)
        XCTAssertTrue(state.contentListVisible)

        state.toggleSidebar()
        XCTAssertEqual(state.visibility, .all)
        XCTAssertTrue(state.sidebarVisible)
        XCTAssertTrue(state.contentListVisible)
    }

    func testToggleContentListPreservesSidebarPreference() {
        var state = OverviewLayoutState(sidebarVisible: false, contentListVisible: true)
        state.toggleContentList()
        XCTAssertEqual(state.visibility, .detailOnly)
        XCTAssertFalse(state.sidebarVisible)

        state.toggleContentList()
        XCTAssertEqual(state.visibility, .doubleColumn)
        XCTAssertFalse(state.sidebarVisible)
        XCTAssertTrue(state.contentListVisible)
    }

    func testToggleSidebarFromDetailOnlyOpensBothLeftColumns() {
        var state = OverviewLayoutState(sidebarVisible: false, contentListVisible: false)
        state.toggleSidebar()
        XCTAssertEqual(state.visibility, .all)
        XCTAssertTrue(state.sidebarVisible)
        XCTAssertTrue(state.contentListVisible)
    }

    func testApplyVisibilityUpdatesFlags() {
        var state = OverviewLayoutState()
        state.apply(.doubleColumn)
        XCTAssertFalse(state.sidebarVisible)
        XCTAssertTrue(state.contentListVisible)

        state.apply(.detailOnly)
        XCTAssertFalse(state.sidebarVisible)
        XCTAssertFalse(state.contentListVisible)

        state.apply(.all)
        XCTAssertTrue(state.sidebarVisible)
        XCTAssertTrue(state.contentListVisible)
    }
}
