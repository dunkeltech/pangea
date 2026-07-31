// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Jan Gehring
//
// This file is part of Pangea. See the LICENSE file for details.

import XCTest
@testable import Pangea

final class DiagramTests: XCTestCase {
    func testEncodeDecodeRoundTrip() {
        let a = DiagramNode(shape: NodeShape.rectangle.rawValue, x: 10, y: 20, width: 140, height: 70, text: "A", colorHex: "#FFFFFF")
        let b = DiagramNode(shape: NodeShape.ellipse.rawValue, x: 200, y: 40, width: 120, height: 90, text: "B", colorHex: "#FFDD00")
        let edge = DiagramEdge(from: a.id, to: b.id, hasArrow: false)
        let diagram = Diagram(nodes: [a, b], edges: [edge])

        let decoded = DiagramStore.decode(DiagramStore.encode(diagram))
        XCTAssertEqual(decoded, diagram)
    }

    func testEdgeStyleRoundTrip() {
        let edge = DiagramEdge(from: UUID(), to: UUID(), hasArrow: true, curveDX: 12, curveDY: -8, dashed: true, thickness: 4)
        let diagram = Diagram(nodes: [], edges: [edge])
        let decoded = DiagramStore.decode(DiagramStore.encode(diagram))
        XCTAssertEqual(decoded.edges.first?.isDashed, true)
        XCTAssertEqual(decoded.edges.first?.resolvedThickness, 4)
        XCTAssertEqual(decoded.edges.first?.isCurved, true)
    }

    func testEdgeStyleDefaults() {
        let edge = DiagramEdge(from: UUID(), to: UUID())
        XCTAssertFalse(edge.isDashed)
        XCTAssertEqual(edge.resolvedThickness, 2)
        XCTAssertFalse(edge.isCurved)
        XCTAssertFalse(edge.hasStartArrow)
        XCTAssertNil(edge.colorHex)
    }

    func testEdgeArrowAndColorRoundTrip() {
        let edge = DiagramEdge(from: UUID(), to: UUID(), hasArrow: false, arrowAtStart: true, colorHex: "#FF0000")
        let decoded = DiagramStore.decode(DiagramStore.encode(Diagram(nodes: [], edges: [edge])))
        XCTAssertEqual(decoded.edges.first?.hasStartArrow, true)
        XCTAssertEqual(decoded.edges.first?.hasArrow, false)
        XCTAssertEqual(decoded.edges.first?.colorHex, "#FF0000")
    }

    func testDecodeNilYieldsEmpty() {
        XCTAssertEqual(DiagramStore.decode(nil), .empty)
    }

    func testDecodeGarbageYieldsEmpty() {
        let garbage = Data("not json".utf8)
        XCTAssertEqual(DiagramStore.decode(garbage), .empty)
    }

    func testEmptyDataYieldsEmpty() {
        XCTAssertEqual(DiagramStore.decode(Data()), .empty)
    }

    func testUnknownShapeFallsBackToRectangle() {
        let node = DiagramNode(shape: "hexagon", x: 0, y: 0, width: 10, height: 10, text: "", colorHex: "#000000")
        XCTAssertEqual(node.nodeShape, .rectangle)
    }

    func testNodeBorderRoundTrip() {
        var node = DiagramNode(shape: NodeShape.rectangle.rawValue, x: 0, y: 0, width: 10, height: 10, text: "", colorHex: "#FFFFFF")
        node.borderColorHex = "#123456"
        node.borderWidth = 4
        let decoded = DiagramStore.decode(DiagramStore.encode(Diagram(nodes: [node], edges: [])))
        XCTAssertEqual(decoded.nodes.first?.borderColorHex, "#123456")
        XCTAssertEqual(decoded.nodes.first?.resolvedBorderWidth, 4)
    }

    func testNodeBorderDefaults() {
        let node = DiagramNode(shape: NodeShape.rectangle.rawValue, x: 0, y: 0, width: 10, height: 10, text: "", colorHex: "#FFFFFF")
        XCTAssertNil(node.borderColorHex)
        XCTAssertEqual(node.resolvedBorderWidth, 1)
    }

    func testImageNodeRoundTrip() {
        var node = DiagramNode(shape: NodeShape.rectangle.rawValue, x: 0, y: 0, width: 100, height: 80, text: "", colorHex: "#FFFFFF")
        node.imageData = Data([0x89, 0x50, 0x4E, 0x47])
        let decoded = DiagramStore.decode(DiagramStore.encode(Diagram(nodes: [node], edges: [])))
        XCTAssertEqual(decoded.nodes.first?.imageData, Data([0x89, 0x50, 0x4E, 0x47]))
        XCTAssertEqual(decoded.nodes.first?.isImage, true)
    }

    func testFrameNodeRoundTrip() {
        let fid = UUID()
        let frame = DiagramNode(shape: NodeShape.frame.rawValue, x: 0, y: 0, width: 300, height: 200, text: "Titel", colorHex: "#F2F2F7")
        var child = DiagramNode(shape: NodeShape.rectangle.rawValue, x: 20, y: 40, width: 60, height: 40, text: "", colorHex: "#FFFFFF")
        child.frameID = fid
        let decoded = DiagramStore.decode(DiagramStore.encode(Diagram(nodes: [frame, child], edges: [])))
        XCTAssertEqual(decoded.nodes.first?.isFrame, true)
        XCTAssertEqual(decoded.nodes.first?.nodeShape, .frame)
        XCTAssertEqual(decoded.nodes.last?.frameID, fid)
        XCTAssertEqual(decoded.nodes.last?.isFrame, false)
    }

    func testEmbedNodeRoundTrip() {
        var node = DiagramNode(shape: NodeShape.rectangle.rawValue, x: 0, y: 0, width: 480, height: 320, text: "", colorHex: "#FFFFFF")
        node.embedURL = "https://docs.google.com/document/d/ABC/edit"
        node.embedTitle = "Titel"
        node.embedText = "Inhalt"
        let decoded = DiagramStore.decode(DiagramStore.encode(Diagram(nodes: [node], edges: [])))
        XCTAssertEqual(decoded.nodes.first?.isEmbed, true)
        XCTAssertEqual(decoded.nodes.first?.embedURL, "https://docs.google.com/document/d/ABC/edit")
        XCTAssertEqual(decoded.nodes.first?.embedText, "Inhalt")
    }

    func testGroupIDRoundTrip() {
        let gid = UUID()
        var a = DiagramNode(shape: NodeShape.rectangle.rawValue, x: 0, y: 0, width: 10, height: 10, text: "", colorHex: "#FFFFFF")
        a.groupID = gid
        let b = DiagramNode(shape: NodeShape.ellipse.rawValue, x: 20, y: 0, width: 10, height: 10, text: "", colorHex: "#FFFFFF")
        let decoded = DiagramStore.decode(DiagramStore.encode(Diagram(nodes: [a, b], edges: [])))
        XCTAssertEqual(decoded.nodes.first?.groupID, gid)
        XCTAssertNil(decoded.nodes.last?.groupID)
    }

    func testNodeWithoutImageIsNotImage() {
        let node = DiagramNode(shape: NodeShape.rectangle.rawValue, x: 0, y: 0, width: 10, height: 10, text: "", colorHex: "#FFFFFF")
        XCTAssertFalse(node.isImage)
    }

    func testNodeGeometryHelpers() {
        let node = DiagramNode(shape: NodeShape.rectangle.rawValue, x: 10, y: 20, width: 100, height: 40, text: "", colorHex: "#FFFFFF")
        XCTAssertEqual(node.center, CGPoint(x: 60, y: 40))
        XCTAssertEqual(node.frame, CGRect(x: 10, y: 20, width: 100, height: 40))
    }
}
