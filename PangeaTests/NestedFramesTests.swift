// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Jan Gehring
//
// This file is part of Pangea. See the LICENSE file for details.

import XCTest
@testable import Pangea

@MainActor
private final class NestedFramesTestStore: WhiteboardStore {
    var notes: [Note] = []

    func fetchWhiteboards() -> [Note] { notes }
    func fetchWhiteboard(id: UUID) -> Note? { notes.first { $0.id == id } }
    func save() {}
}

@MainActor
final class NestedFramesTests: XCTestCase {
    private func makeModel(diagram: Diagram = .empty) -> (note: Note, model: WhiteboardModel) {
        let store = NestedFramesTestStore()
        let note = Note(positionX: 0, positionY: 0, kind: .whiteboard)
        note.diagramData = DiagramStore.encode(diagram)
        store.notes = [note]
        let model = WhiteboardModel(note: note)
        model.whiteboardStore = store
        return (note, model)
    }

    func testDragFrameFullEnclosureVsPartialOverlapVsLargerOverSmaller() {
        let big = DiagramNode(shape: NodeShape.frame.rawValue, x: 100, y: 100, width: 500, height: 400, text: "Big", colorHex: "#F2F2F7")
        let small = DiagramNode(shape: NodeShape.frame.rawValue, x: 700, y: 150, width: 200, height: 150, text: "Small", colorHex: "#FFFFFF")
        let (_, model) = makeModel(diagram: Diagram(nodes: [big, small], edges: []))

        // 1. Partial overlap -> stays nil (strict full enclosure required).
        model.selectOnly(node: small.id)
        model.beginGroupDrag()
        model.groupDrag(translation: CGSize(width: -200, height: 0)) // x = 500..700, overlaps right edge of big (100..600)
        model.endGroupDrag()
        XCTAssertNil(model.diagram.node(small.id)?.frameID)

        // 2. Full enclosure -> small becomes child of big.
        model.selectOnly(node: small.id)
        model.beginGroupDrag()
        model.groupDrag(translation: CGSize(width: -300, height: 50)) // x = 200..400, y = 200..350 inside big
        model.endGroupDrag()
        XCTAssertEqual(model.diagram.node(small.id)?.frameID, big.id)

        // 3. Dragging big over a standalone smaller frame does not nest big into small.
        let standalone = DiagramNode(shape: NodeShape.frame.rawValue, x: 900, y: 200, width: 180, height: 120, text: "Standalone", colorHex: "#FFFFFF")
        model.diagram.nodes.append(standalone)
        model.persist()

        model.selectOnly(node: big.id)
        model.beginGroupDrag()
        model.groupDrag(translation: CGSize(width: 600, height: 0)) // big now spans 700..1200 around standalone
        model.endGroupDrag()
        XCTAssertNil(model.diagram.node(big.id)?.frameID)
        XCTAssertEqual(model.diagram.node(small.id)?.frameID, big.id)
        XCTAssertNil(model.diagram.node(standalone.id)?.frameID)
    }

    func testThreeLevelDragAndPullOutSubFrameKeepsOwnChildren() {
        let outer = DiagramNode(shape: NodeShape.frame.rawValue, x: 100, y: 100, width: 600, height: 500, text: "Outer", colorHex: "#F2F2F7")
        var middle = DiagramNode(shape: NodeShape.frame.rawValue, x: 150, y: 150, width: 420, height: 360, text: "Middle", colorHex: "#FFFFFF")
        middle.frameID = outer.id
        var inner = DiagramNode(shape: NodeShape.frame.rawValue, x: 200, y: 200, width: 220, height: 180, text: "Inner", colorHex: "#FFFFFF")
        inner.frameID = middle.id
        var leaf = DiagramNode(shape: NodeShape.rectangle.rawValue, x: 230, y: 240, width: 100, height: 50, text: "Leaf", colorHex: "#FFFFFF")
        leaf.frameID = inner.id

        let (_, model) = makeModel(diagram: Diagram(nodes: [outer, middle, inner, leaf], edges: []))

        // Dragging outer carries middle, inner, and leaf together.
        model.selectOnly(node: outer.id)
        model.beginGroupDrag()
        model.groupDrag(translation: CGSize(width: 100, height: 80))
        model.endGroupDrag()

        XCTAssertEqual(model.diagram.node(outer.id)?.x, 200)
        XCTAssertEqual(model.diagram.node(middle.id)?.x, 250)
        XCTAssertEqual(model.diagram.node(inner.id)?.x, 300)
        XCTAssertEqual(model.diagram.node(leaf.id)?.x, 330)
        XCTAssertEqual(model.diagram.node(middle.id)?.frameID, outer.id)
        XCTAssertEqual(model.diagram.node(inner.id)?.frameID, middle.id)
        XCTAssertEqual(model.diagram.node(leaf.id)?.frameID, inner.id)

        // Pulling middle out of outer leaves middle at root while keeping inner + leaf inside middle.
        model.selectOnly(node: middle.id)
        model.beginGroupDrag()
        model.groupDrag(translation: CGSize(width: 700, height: 0))
        model.endGroupDrag()

        XCTAssertNil(model.diagram.node(middle.id)?.frameID)
        XCTAssertEqual(model.diagram.node(inner.id)?.frameID, middle.id)
        XCTAssertEqual(model.diagram.node(leaf.id)?.frameID, inner.id)
        XCTAssertEqual(model.diagram.node(leaf.id)?.x, 1030)
    }

    func testHitTestingAndEdgeDraftTargetDeepestFrameEvenWithReversedNodeOrder() {
        let outer = DiagramNode(shape: NodeShape.frame.rawValue, x: 100, y: 100, width: 500, height: 400, text: "Outer", colorHex: "#F2F2F7")
        var inner = DiagramNode(shape: NodeShape.frame.rawValue, x: 180, y: 180, width: 220, height: 160, text: "Inner", colorHex: "#FFFFFF")
        inner.frameID = outer.id
        let source = DiagramNode(shape: NodeShape.rectangle.rawValue, x: 700, y: 200, width: 100, height: 50, text: "Source", colorHex: "#FFFFFF")

        // Insert inner BEFORE outer in nodes array.
        let (_, model) = makeModel(diagram: Diagram(nodes: [inner, outer, source], edges: []))

        XCTAssertEqual(model.hitTestNode(at: CGPoint(x: 240, y: 240)), inner.id)
        XCTAssertEqual(model.hitTestNode(at: CGPoint(x: 130, y: 130)), outer.id)

        model.updateDraft(from: source.id, at: CGPoint(x: 240, y: 240))
        model.finishDraft(at: CGPoint(x: 240, y: 240))
        XCTAssertEqual(model.diagram.edges.count, 1)
        XCTAssertEqual(model.diagram.edges.first?.to, inner.id)
    }

    func testDeletingMiddleFrameReparentsChildrenToSurvivingOuterFrame() {
        let outer = DiagramNode(shape: NodeShape.frame.rawValue, x: 100, y: 100, width: 500, height: 400, text: "Outer", colorHex: "#F2F2F7")
        var middle = DiagramNode(shape: NodeShape.frame.rawValue, x: 140, y: 140, width: 340, height: 280, text: "Middle", colorHex: "#FFFFFF")
        middle.frameID = outer.id
        var inner = DiagramNode(shape: NodeShape.frame.rawValue, x: 180, y: 180, width: 200, height: 150, text: "Inner", colorHex: "#FFFFFF")
        inner.frameID = middle.id
        var leaf = DiagramNode(shape: NodeShape.rectangle.rawValue, x: 210, y: 210, width: 80, height: 40, text: "Leaf", colorHex: "#FFFFFF")
        leaf.frameID = middle.id

        let (_, model) = makeModel(diagram: Diagram(nodes: [outer, middle, inner, leaf], edges: []))
        model.selectOnly(node: middle.id)
        model.deleteSelection()

        XCTAssertNil(model.diagram.node(middle.id))
        XCTAssertEqual(model.diagram.node(inner.id)?.frameID, outer.id)
        XCTAssertEqual(model.diagram.node(leaf.id)?.frameID, outer.id)

        // Deleting outer too orphans inner and leaf to root (nil).
        model.selectOnly(node: outer.id)
        model.deleteSelection()
        XCTAssertNil(model.diagram.node(inner.id)?.frameID)
        XCTAssertNil(model.diagram.node(leaf.id)?.frameID)
    }

    func testCopyPasteRemapsNestedFrameIDsAndAddDuplicateContainment() throws {
        let outer = DiagramNode(shape: NodeShape.frame.rawValue, x: 100, y: 100, width: 600, height: 500, text: "Outer", colorHex: "#F2F2F7")
        var inner = DiagramNode(shape: NodeShape.frame.rawValue, x: 160, y: 160, width: 240, height: 180, text: "Inner", colorHex: "#FFFFFF")
        inner.frameID = outer.id
        var leaf = DiagramNode(shape: NodeShape.rectangle.rawValue, x: 190, y: 200, width: 100, height: 50, text: "Leaf", colorHex: "#FFFFFF")
        leaf.frameID = inner.id

        let (_, model) = makeModel(diagram: Diagram(nodes: [outer, inner, leaf], edges: []))

        // Copy inner + leaf together and paste -> pasted leaf points to pasted inner,
        // and pasted inner stays inside outer because (184..424, 184..364) still fits inside outer!
        model.selectedNodes = [inner.id, leaf.id]
        model.copySelection()
        model.pasteClipboard()

        let pastedInner = try XCTUnwrap(model.diagram.nodes.last { $0.isFrame && $0.id != inner.id && $0.id != outer.id })
        let pastedLeaf = try XCTUnwrap(model.diagram.nodes.last { !$0.isFrame && $0.id != leaf.id })
        XCTAssertEqual(pastedInner.frameID, outer.id)
        XCTAssertEqual(pastedLeaf.frameID, pastedInner.id)

        // Duplicate small frame inside big frame -> duplicate stays inside big frame if it fits.
        let big = DiagramNode(shape: NodeShape.frame.rawValue, x: 1000, y: 100, width: 700, height: 400, text: "Big", colorHex: "#F2F2F7")
        var small = DiagramNode(shape: NodeShape.frame.rawValue, x: 1040, y: 140, width: 160, height: 120, text: "Small", colorHex: "#FFFFFF")
        small.frameID = big.id
        model.diagram.nodes.append(contentsOf: [big, small])
        model.duplicate(small.id)
        let dup = try XCTUnwrap(model.diagram.nodes.last)
        XCTAssertNotEqual(dup.id, small.id)
        XCTAssertEqual(dup.frameID, big.id)

        // addFrame centred inside big frame (1000..1700, 100..500) -> 360x260 fits inside 700x400.
        model.visibleRect = CGRect(x: 1000, y: 100, width: 700, height: 400)
        model.addFrame()
        let added = try XCTUnwrap(model.diagram.nodes.last)
        XCTAssertEqual(added.frameID, big.id)
    }
}
