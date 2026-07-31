// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Jan Gehring
//
// This file is part of Pangea. See the LICENSE file for details.

import XCTest
@testable import Pangea

final class ListParserTests: XCTestCase {
    func testBulletWithContent() {
        XCTAssertEqual(ListParser.lineInfo("• Milch"),
                       ListParser.LineInfo(markerLength: 2, marker: .bullet, contentIsEmpty: false))
    }

    func testStarTreatedAsBullet() {
        XCTAssertEqual(ListParser.lineInfo("* Milch"),
                       ListParser.LineInfo(markerLength: 2, marker: .bullet, contentIsEmpty: false))
    }

    func testEmptyBullet() {
        XCTAssertEqual(ListParser.lineInfo("• "),
                       ListParser.LineInfo(markerLength: 2, marker: .bullet, contentIsEmpty: true))
    }

    func testNumberedWithContent() {
        XCTAssertEqual(ListParser.lineInfo("1. Brot"),
                       ListParser.LineInfo(markerLength: 3, marker: .numbered(1), contentIsEmpty: false))
    }

    func testEmptyNumbered() {
        XCTAssertEqual(ListParser.lineInfo("3. "),
                       ListParser.LineInfo(markerLength: 3, marker: .numbered(3), contentIsEmpty: true))
    }

    func testRequiresTrailingSpace() {
        XCTAssertNil(ListParser.lineInfo("*bold"))
        XCTAssertNil(ListParser.lineInfo("1.5 liter"))
        XCTAssertNil(ListParser.lineInfo("plain text"))
    }

    func testContinuationPrefix() {
        XCTAssertEqual(ListParser.continuationPrefix(for: .bullet), "• ")
        XCTAssertEqual(ListParser.continuationPrefix(for: .numbered(2)), "3. ")
    }

    func testLeadingStarOffset() {
        XCTAssertEqual(ListParser.leadingStarOffset(in: "* item"), 0)
        XCTAssertEqual(ListParser.leadingStarOffset(in: "  * item"), 2)
        XCTAssertNil(ListParser.leadingStarOffset(in: "*bold"))
        XCTAssertNil(ListParser.leadingStarOffset(in: "text * mid"))
    }
}
