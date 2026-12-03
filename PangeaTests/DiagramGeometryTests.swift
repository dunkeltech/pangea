// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Jan Gehring
//
// This file is part of Pangea. See the LICENSE file for details.

import XCTest
@testable import Pangea

final class DiagramGeometryTests: XCTestCase {
    private func assertPoint(_ p: CGPoint, _ x: CGFloat, _ y: CGFloat, accuracy: CGFloat = 0.001, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(p.x, x, accuracy: accuracy, file: file, line: line)
        XCTAssertEqual(p.y, y, accuracy: accuracy, file: file, line: line)
    }

    private let rect = CGRect(x: 0, y: 0, width: 100, height: 50) // center (50,25)

    func testRectangleBorderRight() {
        let p = DiagramGeometry.borderPoint(of: rect, shape: .rectangle, towards: CGPoint(x: 200, y: 25))
        assertPoint(p, 100, 25)
    }

    func testRectangleBorderDown() {
        let p = DiagramGeometry.borderPoint(of: rect, shape: .rectangle, towards: CGPoint(x: 50, y: 200))
        assertPoint(p, 50, 50)
    }

    func testStickyNoteBorderRight() {
        let p = DiagramGeometry.borderPoint(of: rect, shape: .stickyNote, towards: CGPoint(x: 200, y: 25))
        assertPoint(p, 100, 25)
    }

    func testEllipseBorderRight() {
        let p = DiagramGeometry.borderPoint(of: rect, shape: .ellipse, towards: CGPoint(x: 200, y: 25))
        assertPoint(p, 100, 25)
    }

    func testEllipseBorderDown() {
        let p = DiagramGeometry.borderPoint(of: rect, shape: .ellipse, towards: CGPoint(x: 50, y: 200))
        assertPoint(p, 50, 50)
    }

    func testBorderTowardsCentreReturnsCentre() {
        let p = DiagramGeometry.borderPoint(of: rect, shape: .rectangle, towards: CGPoint(x: 50, y: 25))
        assertPoint(p, 50, 25)
    }

    func testDistancePerpendicular() {
        let d = DiagramGeometry.distance(from: CGPoint(x: 5, y: 3), toSegment: CGPoint(x: 0, y: 0), CGPoint(x: 10, y: 0))
        XCTAssertEqual(d, 3, accuracy: 0.001)
    }

    func testDistanceOnSegmentIsZero() {
        let d = DiagramGeometry.distance(from: CGPoint(x: 5, y: 0), toSegment: CGPoint(x: 0, y: 0), CGPoint(x: 10, y: 0))
        XCTAssertEqual(d, 0, accuracy: 0.001)
    }

    func testDistanceClampsToEndpoint() {
        let d = DiagramGeometry.distance(from: CGPoint(x: -5, y: 0), toSegment: CGPoint(x: 0, y: 0), CGPoint(x: 10, y: 0))
        XCTAssertEqual(d, 5, accuracy: 0.001)
    }

    func testArrowHeadReturnsTwoDistinctBarbs() {
        let barbs = DiagramGeometry.arrowHead(at: CGPoint(x: 10, y: 0), from: CGPoint(x: 0, y: 0), size: 6)
        XCTAssertEqual(barbs.count, 2)
        // Barbs sit behind the tip (smaller x) and off-axis (non-zero y).
        XCTAssertLessThan(barbs[0].x, 10)
        XCTAssertLessThan(barbs[1].x, 10)
        XCTAssertNotEqual(barbs[0].y, barbs[1].y, accuracy: 0.0)
    }

    func testArrowHeadZeroLength() {
        let barbs = DiagramGeometry.arrowHead(at: CGPoint(x: 5, y: 5), from: CGPoint(x: 5, y: 5), size: 6)
        assertPoint(barbs[0], 5, 5)
        assertPoint(barbs[1], 5, 5)
    }

    func testQuadraticEndpoints() {
        let a = CGPoint(x: 0, y: 0), c = CGPoint(x: 10, y: 10), b = CGPoint(x: 20, y: 0)
        assertPoint(DiagramGeometry.quadraticPoint(a, c, b, t: 0), 0, 0)
        assertPoint(DiagramGeometry.quadraticPoint(a, c, b, t: 1), 20, 0)
    }

    func testQuadraticMidpoint() {
        let a = CGPoint(x: 0, y: 0), c = CGPoint(x: 10, y: 10), b = CGPoint(x: 20, y: 0)
        assertPoint(DiagramGeometry.quadraticPoint(a, c, b, t: 0.5), 10, 5)
    }

    func testDistanceToQuadraticOnCurveIsNearZero() {
        let a = CGPoint(x: 0, y: 0), c = CGPoint(x: 10, y: 10), b = CGPoint(x: 20, y: 0)
        let onCurve = DiagramGeometry.quadraticPoint(a, c, b, t: 0.5) // (10,5)
        let d = DiagramGeometry.distanceToQuadratic(from: onCurve, a: a, control: c, b: b)
        XCTAssertLessThan(d, 0.5)
    }
}
