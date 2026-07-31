// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Jan Gehring
//
// This file is part of Pangea. See the LICENSE file for details.

import XCTest
@testable import Pangea

final class ProfileManagerTests: XCTestCase {
    func testDefaultProfileUsesLegacyLocations() {
        XCTAssertEqual(ProfileManager.keychainPrefix(for: ProfileManager.defaultID), "")
        XCTAssertNil(ProfileManager.storeURL(ProfileManager.defaultID))
        XCTAssertTrue(ProfileManager.resolveDefaults(ProfileManager.defaultID) === UserDefaults.standard)
    }

    func testNamedProfileIsIsolated() {
        let id = "abc123"
        XCTAssertEqual(ProfileManager.keychainPrefix(for: id), "abc123/")
        let url = ProfileManager.storeURL(id)
        XCTAssertNotNil(url)
        XCTAssertTrue(url!.path.contains("Profiles/abc123"))
        XCTAssertEqual(url!.lastPathComponent, "Pangea.store")
        XCTAssertFalse(ProfileManager.resolveDefaults(id) === UserDefaults.standard)
    }
}
