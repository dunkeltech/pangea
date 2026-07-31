// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Jan Gehring
//
// This file is part of Pangea. See the LICENSE file for details.

import XCTest
@testable import Pangea

final class ResearchToolsTests: XCTestCase {
    func testAllowedPublicHosts() {
        XCTAssertTrue(HTTPRequestTool.isAllowedHost("api.github.com"))
        XCTAssertTrue(HTTPRequestTool.isAllowedHost("docs.github.com"))
    }

    func testBlocksInternalHosts() {
        for host in ["localhost", "127.0.0.1", "10.0.0.5", "192.168.1.10",
                     "172.16.0.1", "172.31.255.255", "169.254.0.1", "printer.local", "::1", nil] {
            XCTAssertFalse(HTTPRequestTool.isAllowedHost(host), "should block \(host ?? "nil")")
        }
    }

    func testAllows172NonPrivate() {
        XCTAssertTrue(HTTPRequestTool.isAllowedHost("172.15.0.1"))
        XCTAssertTrue(HTTPRequestTool.isAllowedHost("172.32.0.1"))
    }

    func testDefinitionsGatedByEnabledSet() {
        XCTAssertTrue(ResearchTools.definitions(enabled: []).isEmpty)
        let defs = ResearchTools.definitions(enabled: ["http_request"])
        XCTAssertEqual(defs.count, 1)
        let function = defs.first?["function"] as? [String: Any]
        XCTAssertEqual(function?["name"] as? String, "http_request")
    }
}
