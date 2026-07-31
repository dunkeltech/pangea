// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Jan Gehring
//
// This file is part of Pangea. See the LICENSE file for details.

import XCTest
import CoreGraphics
@testable import Pangea

final class MiroExportTests: XCTestCase {
    private func node(_ shape: NodeShape, color: String = "#FFFFFF") -> DiagramNode {
        DiagramNode(shape: shape.rawValue, x: 100, y: 200, width: 150, height: 72, text: "Hi", colorHex: color)
    }

    func testRectangleMapsToShapeAtCenter() {
        var n = node(.rectangle)
        n.borderColorHex = "#FF0000"; n.borderWidth = 3
        guard case .shape(let s) = MiroExport.item(for: n, offset: .zero) else { return XCTFail() }
        XCTAssertEqual(s.data.shape, "rectangle")
        XCTAssertEqual(s.position.x, 175)  // 100 + 150/2
        XCTAssertEqual(s.position.y, 236)  // 200 + 72/2
        XCTAssertEqual(s.position.origin, "center")
        XCTAssertEqual(s.geometry.width, 150)
        XCTAssertEqual(s.style.fillColor, "#FFFFFF")
        XCTAssertEqual(s.style.borderColor, "#FF0000")
        XCTAssertEqual(s.style.borderWidth, "3")
    }

    func testEllipseMapsToCircle() {
        guard case .shape(let s) = MiroExport.item(for: node(.ellipse), offset: .zero) else { return XCTFail() }
        XCTAssertEqual(s.data.shape, "circle")
    }

    func testTextTileMapsToTextItem() {
        let n = DiagramNode(shape: NodeShape.text.rawValue, x: 0, y: 0, width: 140, height: 40, text: "Label", colorHex: "#000000")
        guard case .text(let t) = MiroExport.item(for: n, offset: .zero) else { return XCTFail() }
        XCTAssertEqual(t.data.content, "Label")
        XCTAssertEqual(t.style.color, "#000000")
        XCTAssertEqual(t.geometry.width, 140)
    }

    func testCenterOffsetSubtracted() {
        guard case .shape(let s) = MiroExport.item(for: node(.rectangle), offset: CGVector(dx: 175, dy: 236)) else { return XCTFail() }
        XCTAssertEqual(s.position.x, 0)
        XCTAssertEqual(s.position.y, 0)
    }

    func testParentedItemUsesFrameRelativePosition() {
        // center = (240,170); frame top-left (200,150) → relative (40,20).
        let n = DiagramNode(shape: NodeShape.rectangle.rawValue, x: 220, y: 160, width: 40, height: 20, text: "", colorHex: "#FFFFFF")
        let parent = MiroExport.ParentContext(id: "FRAME1", frameTopLeft: CGPoint(x: 200, y: 150))
        guard case .shape(let s) = MiroExport.item(for: n, offset: CGVector(dx: 1000, dy: 1000), parent: parent) else { return XCTFail() }
        XCTAssertEqual(s.position.x, 40)  // frame-relative; ignores the global offset
        XCTAssertEqual(s.position.y, 20)
        XCTAssertEqual(s.parent?.id, "FRAME1")
    }

    func testUnparentedItemHasNoParent() {
        let n = DiagramNode(shape: NodeShape.rectangle.rawValue, x: 0, y: 0, width: 10, height: 10, text: "", colorHex: "#FFFFFF")
        guard case .shape(let s) = MiroExport.item(for: n, offset: .zero) else { return XCTFail() }
        XCTAssertNil(s.parent)
    }

    func testConnectorCapsAndStyle() {
        var e = DiagramEdge(from: UUID(), to: UUID(), hasArrow: true, arrowAtStart: true, colorHex: "#00FF00")
        e.dashed = true; e.thickness = 4
        let c = MiroExport.connector(e, from: "A", to: "B")
        XCTAssertEqual(c.startItem.id, "A")
        XCTAssertEqual(c.endItem.id, "B")
        XCTAssertEqual(c.style.startStrokeCap, "arrow")
        XCTAssertEqual(c.style.endStrokeCap, "arrow")
        XCTAssertEqual(c.style.strokeStyle, "dashed")
        XCTAssertEqual(c.style.strokeWidth, "4")
        XCTAssertEqual(c.style.strokeColor, "#00FF00")
    }

    func testConnectorNoArrowsDefaults() {
        let e = DiagramEdge(from: UUID(), to: UUID(), hasArrow: false)
        let c = MiroExport.connector(e, from: "A", to: "B")
        XCTAssertEqual(c.style.startStrokeCap, "none")
        XCTAssertEqual(c.style.endStrokeCap, "none")
        XCTAssertEqual(c.style.strokeStyle, "normal")
        XCTAssertEqual(c.style.strokeColor, "#1a1a1a")
    }

    func testEscapeHTML() {
        XCTAssertEqual(MiroExport.escapeHTML("a<b>&\nc"), "a&lt;b&gt;&amp;<br>c")
    }

    func testBoardIDFromURL() {
        XCTAssertEqual(MiroBoardID.parse("https://miro.com/app/board/uXjVN123=/"), "uXjVN123=")
        XCTAssertEqual(MiroBoardID.parse("https://miro.com/app/board/abc%3D/?share_link_id=1"), "abc=")
    }

    func testBoardIDRaw() {
        XCTAssertEqual(MiroBoardID.parse("  uXjVNabc=  "), "uXjVNabc=")
        XCTAssertNil(MiroBoardID.parse("   "))
    }
}
