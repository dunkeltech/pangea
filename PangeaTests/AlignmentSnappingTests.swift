// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Jan Gehring
//
// This file is part of Pangea. See the LICENSE file for details.

import XCTest
import CoreGraphics
@testable import Pangea

final class AlignmentSnappingTests: XCTestCase {
    private let staticRect = CGRect(x: 100, y: 100, width: 80, height: 40) // center (140,120)

    func testSnapsLeftEdgeWithinThreshold() {
        let moving = CGRect(x: 103, y: 300, width: 50, height: 40)
        let result = AlignmentSnapping.snap(moving: moving, statics: [staticRect], threshold: 8)
        XCTAssertEqual(result.offset.width, -3, accuracy: 0.001) // 103 → 100
        XCTAssertEqual(result.guides.count, 1)
        XCTAssertEqual(result.guides.first?.axis, .vertical)
        XCTAssertEqual(result.guides.first?.position, 100)
    }

    func testNoSnapBeyondThreshold() {
        let moving = CGRect(x: 200, y: 300, width: 50, height: 40)
        let result = AlignmentSnapping.snap(moving: moving, statics: [staticRect], threshold: 8)
        XCTAssertEqual(result.offset, .zero)
        XCTAssertTrue(result.guides.isEmpty)
    }

    func testSnapsCentresOnBothAxes() {
        let moving = CGRect(x: 113, y: 98, width: 50, height: 40) // center (138,118)
        let result = AlignmentSnapping.snap(moving: moving, statics: [staticRect], threshold: 8)
        XCTAssertEqual(result.offset.width, 2, accuracy: 0.001)  // centre 138 → 140
        XCTAssertEqual(result.offset.height, 2, accuracy: 0.001)
        XCTAssertEqual(result.guides.count, 2)
    }

    func testNoStaticsYieldsNoSnap() {
        let moving = CGRect(x: 10, y: 10, width: 20, height: 20)
        let result = AlignmentSnapping.snap(moving: moving, statics: [], threshold: 8)
        XCTAssertEqual(result.offset, .zero)
        XCTAssertTrue(result.guides.isEmpty)
    }
}
