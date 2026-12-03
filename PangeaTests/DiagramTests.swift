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

        let sticky = DiagramNode(shape: NodeShape.stickyNote.rawValue, x: 0, y: 0, width: 160, height: 160, text: "Idea", colorHex: "#FDE68A")
        XCTAssertEqual(sticky.nodeShape, .stickyNote)
        XCTAssertEqual(sticky.resolvedBorderWidth, 0)
        XCTAssertTrue(NodeShape.paletteCases.contains(.stickyNote))
    }

    func testStickyNoteRoundTrip() {
        var sticky = DiagramNode(shape: NodeShape.stickyNote.rawValue, x: 50, y: 80, width: 160, height: 160, text: "Note", colorHex: "#FDE68A")
        sticky.borderWidth = 2
        let decoded = DiagramStore.decode(DiagramStore.encode(Diagram(nodes: [sticky], edges: [])))
        XCTAssertEqual(decoded.nodes.first?.nodeShape, .stickyNote)
        XCTAssertEqual(decoded.nodes.first?.resolvedBorderWidth, 2)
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

    func testNestedFrameRoundTripAndReferenceFrameIDBackwardsCompat() {
        let outer = DiagramNode(shape: NodeShape.frame.rawValue, x: 0, y: 0, width: 500, height: 400, text: "Outer", colorHex: "#F2F2F7")
        var inner = DiagramNode(shape: NodeShape.frame.rawValue, x: 40, y: 50, width: 300, height: 220, text: "Inner", colorHex: "#FFFFFF")
        inner.frameID = outer.id
        var leaf = DiagramNode(shape: NodeShape.rectangle.rawValue, x: 80, y: 90, width: 100, height: 50, text: "Leaf", colorHex: "#FFFFFF")
        leaf.frameID = inner.id

        let ref = DiagramFrameReference(
            sourceWhiteboardID: UUID(),
            sourceFrameID: UUID(),
            x: 100,
            y: 100,
            frameID: outer.id
        )
        let diagram = Diagram(nodes: [inner, leaf, outer], edges: [], frameReferences: [ref])
        let decoded = DiagramStore.decode(DiagramStore.encode(diagram))
        XCTAssertEqual(decoded, diagram)
        XCTAssertEqual(decoded.frameReferences.first?.frameID, outer.id)

        let legacyRefJSON = Data("""
        {"nodes":[],"edges":[],"frameReferences":[{"id":"00000000-0000-0000-0000-000000000001","sourceWhiteboardID":"00000000-0000-0000-0000-000000000002","sourceFrameID":"00000000-0000-0000-0000-000000000003","x":10,"y":20}]}
        """.utf8)
        let legacyDecoded = DiagramStore.decode(legacyRefJSON)
        XCTAssertEqual(legacyDecoded.frameReferences.count, 1)
        XCTAssertNil(legacyDecoded.frameReferences.first?.frameID)
    }

    func testHierarchyHelpersOrderingContainmentAndCycleSafety() {
        let outer = DiagramNode(shape: NodeShape.frame.rawValue, x: 0, y: 0, width: 600, height: 500, text: "Outer", colorHex: "#F2F2F7")
        var middle = DiagramNode(shape: NodeShape.frame.rawValue, x: 50, y: 50, width: 400, height: 350, text: "Middle", colorHex: "#F2F2F7")
        middle.frameID = outer.id
        var inner = DiagramNode(shape: NodeShape.frame.rawValue, x: 100, y: 100, width: 200, height: 150, text: "Inner", colorHex: "#F2F2F7")
        inner.frameID = middle.id
        var leaf = DiagramNode(shape: NodeShape.rectangle.rawValue, x: 120, y: 120, width: 80, height: 40, text: "Leaf", colorHex: "#FFFFFF")
        leaf.frameID = inner.id

        // Deliberately insert inner before outer to verify depth-based ordering.
        let diagram = Diagram(nodes: [inner, leaf, middle, outer], edges: [])

        XCTAssertEqual(diagram.frameDepth(of: outer.id), 0)
        XCTAssertEqual(diagram.frameDepth(of: middle.id), 1)
        XCTAssertEqual(diagram.frameDepth(of: inner.id), 2)
        XCTAssertEqual(diagram.frameDepth(of: leaf.id), 3)
        XCTAssertEqual(diagram.orderedFrames.map(\.id), [outer.id, middle.id, inner.id])
        XCTAssertEqual(diagram.frameAncestors(of: leaf.id), [inner.id, middle.id, outer.id])
        XCTAssertEqual(diagram.frameDescendants(of: outer.id), [middle.id, inner.id, leaf.id])
        XCTAssertEqual(diagram.frameDescendants(of: middle.id), [inner.id, leaf.id])

        // Point containment picks deepest frame.
        XCTAssertEqual(diagram.frameContaining(point: CGPoint(x: 150, y: 150)), inner.id)
        XCTAssertEqual(diagram.frameContaining(point: CGPoint(x: 70, y: 70)), middle.id)
        XCTAssertEqual(diagram.frameContaining(point: CGPoint(x: 550, y: 450)), outer.id)

        // Rect containment requires strict full enclosure and strictly larger frame.
        XCTAssertEqual(diagram.frameContaining(rect: CGRect(x: 120, y: 120, width: 80, height: 60)), inner.id)
        // Equal size to inner -> cannot nest inside inner, falls back to middle.
        XCTAssertEqual(diagram.frameContaining(rect: inner.frame), middle.id)
        // Partial overlap across inner edge -> middle encloses it, inner does not.
        XCTAssertEqual(diagram.frameContaining(rect: CGRect(x: 80, y: 120, width: 150, height: 80)), middle.id)
        // Larger than outer -> nil.
        XCTAssertNil(diagram.frameContaining(rect: CGRect(x: -10, y: -10, width: 700, height: 600)))

        // Surviving ancestor when removing middle.
        XCTAssertEqual(diagram.survivingFrameAncestor(of: middle.id, removing: [middle.id]), outer.id)
        XCTAssertNil(diagram.survivingFrameAncestor(of: middle.id, removing: [middle.id, outer.id]))

        // Cycle safety: A -> B -> A must not infinite-loop.
        let idA = UUID()
        let idB = UUID()
        var cycA = DiagramNode(id: idA, shape: NodeShape.frame.rawValue, x: 0, y: 0, width: 200, height: 200, text: "A", colorHex: "#FFFFFF")
        var cycB = DiagramNode(id: idB, shape: NodeShape.frame.rawValue, x: 10, y: 10, width: 100, height: 100, text: "B", colorHex: "#FFFFFF")
        cycA.frameID = idB
        cycB.frameID = idA
        let cyclic = Diagram(nodes: [cycA, cycB], edges: [])
        XCTAssertEqual(cyclic.frameAncestors(of: idA), [idB])
        XCTAssertEqual(cyclic.frameDescendants(of: idA), [idB])
        XCTAssertEqual(cyclic.orderedFrames.count, 2)
    }
}
