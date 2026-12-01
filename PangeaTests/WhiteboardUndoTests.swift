// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Jan Gehring
//
// This file is part of Pangea. See the LICENSE file for details.

import XCTest
import CoreGraphics
@testable import Pangea

@MainActor
final class WhiteboardUndoTests: XCTestCase {
    private func makeModel(_ diagram: Diagram = .empty) -> WhiteboardModel {
        let note = Note(positionX: 0, positionY: 0, kind: .whiteboard)
        if !diagram.nodes.isEmpty || !diagram.edges.isEmpty {
            note.diagramData = DiagramStore.encode(diagram)
        }
        return WhiteboardModel(note: note)
    }

    func testInitiallyCannotUndoOrRedo() {
        let model = makeModel()
        XCTAssertFalse(model.canUndo)
        XCTAssertFalse(model.canRedo)
    }

    func testAddNodeAndEndEditingUndoRedo() {
        let model = makeModel()
        model.addNode(.rectangle, colorHex: "#FFFFFF")
        XCTAssertEqual(model.diagram.nodes.count, 1)
        let addedID = model.diagram.nodes[0].id
        XCTAssertEqual(model.selectedNodes, [addedID])
        XCTAssertTrue(model.canUndo)

        // Closing editor without changing text does not push a duplicate undo step.
        model.endEditing()
        model.undo()
        XCTAssertTrue(model.diagram.nodes.isEmpty)
        XCTAssertTrue(model.selectedNodes.isEmpty)
        XCTAssertFalse(model.canUndo)
        XCTAssertTrue(model.canRedo)

        model.redo()
        XCTAssertEqual(model.diagram.nodes.count, 1)
        XCTAssertEqual(model.selectedNodes, [addedID])
        XCTAssertTrue(model.canUndo)
        XCTAssertFalse(model.canRedo)
    }

    func testAddNodeThenTypeTextProducesTwoUndoSteps() {
        let model = makeModel()
        model.addNode(.rectangle)
        let id = model.diagram.nodes[0].id
        model.setText(id, "Hello")
        model.endEditing()

        XCTAssertEqual(model.diagram.node(id)?.text, "Hello")
        model.undo()
        XCTAssertEqual(model.diagram.node(id)?.text, "")
        XCTAssertEqual(model.diagram.nodes.count, 1)

        model.undo()
        XCTAssertTrue(model.diagram.nodes.isEmpty)

        model.redo()
        XCTAssertEqual(model.diagram.node(id)?.text, "")
        model.redo()
        XCTAssertEqual(model.diagram.node(id)?.text, "Hello")
    }

    func testDeleteSelectionRestoresNodesEdgesFramesAndSelection() {
        let frame = DiagramNode(shape: NodeShape.frame.rawValue, x: 0, y: 0, width: 300, height: 300, text: "Frame", colorHex: "#F2F2F7")
        var child = DiagramNode(shape: NodeShape.rectangle.rawValue, x: 40, y: 40, width: 100, height: 60, text: "Child", colorHex: "#FFFFFF")
        child.frameID = frame.id
        let other = DiagramNode(shape: NodeShape.ellipse.rawValue, x: 400, y: 40, width: 100, height: 60, text: "Other", colorHex: "#FFFFFF")
        let edge = DiagramEdge(from: child.id, to: other.id)
        let model = makeModel(Diagram(nodes: [frame, child, other], edges: [edge]))

        model.selectedNodes = [frame.id, other.id]
        model.deleteSelection()

        XCTAssertEqual(model.diagram.nodes.map(\.id), [child.id])
        XCTAssertNil(model.diagram.node(child.id)?.frameID)
        XCTAssertTrue(model.diagram.edges.isEmpty)
        XCTAssertTrue(model.selectedNodes.isEmpty)

        model.undo()
        XCTAssertEqual(Set(model.diagram.nodes.map(\.id)), [frame.id, child.id, other.id])
        XCTAssertEqual(model.diagram.node(child.id)?.frameID, frame.id)
        XCTAssertEqual(model.diagram.edges, [edge])
        XCTAssertEqual(model.selectedNodes, [frame.id, other.id])

        model.redo()
        XCTAssertEqual(model.diagram.nodes.map(\.id), [child.id])
        XCTAssertNil(model.diagram.node(child.id)?.frameID)
        XCTAssertTrue(model.diagram.edges.isEmpty)
    }

    func testGroupDragUndoRedoAndNoOpDragSkipped() {
        let node = DiagramNode(shape: NodeShape.rectangle.rawValue, x: 100, y: 100, width: 100, height: 50, text: "N", colorHex: "#FFFFFF")
        let model = makeModel(Diagram(nodes: [node], edges: []))
        model.selectOnly(node: node.id)

        // No-op drag (zero translation) creates no undo step.
        model.beginGroupDrag()
        model.groupDrag(translation: .zero)
        model.endGroupDrag()
        XCTAssertFalse(model.canUndo)

        model.beginGroupDrag()
        model.groupDrag(translation: CGSize(width: 50, height: 30))
        model.endGroupDrag()
        XCTAssertEqual(model.diagram.node(node.id)?.x, 150)
        XCTAssertEqual(model.diagram.node(node.id)?.y, 130)
        XCTAssertTrue(model.canUndo)

        model.undo()
        XCTAssertEqual(model.diagram.node(node.id)?.x, 100)
        XCTAssertEqual(model.diagram.node(node.id)?.y, 100)

        model.redo()
        XCTAssertEqual(model.diagram.node(node.id)?.x, 150)
        XCTAssertEqual(model.diagram.node(node.id)?.y, 130)
    }

    func testResizeUndoRedoAndNoOpSkipped() {
        let node = DiagramNode(shape: NodeShape.rectangle.rawValue, x: 100, y: 100, width: 100, height: 50, text: "", colorHex: "#FFFFFF")
        let model = makeModel(Diagram(nodes: [node], edges: []))

        model.beginResize(node.id)
        model.resize(node.id, translation: .zero)
        model.endResize(node.id)
        XCTAssertFalse(model.canUndo)

        model.beginResize(node.id)
        model.resize(node.id, translation: CGSize(width: 40, height: 20))
        model.endResize(node.id)
        XCTAssertEqual(model.diagram.node(node.id)?.width, 140)
        XCTAssertEqual(model.diagram.node(node.id)?.height, 70)

        model.undo()
        XCTAssertEqual(model.diagram.node(node.id)?.width, 100)
        XCTAssertEqual(model.diagram.node(node.id)?.height, 50)

        model.redo()
        XCTAssertEqual(model.diagram.node(node.id)?.width, 140)
        XCTAssertEqual(model.diagram.node(node.id)?.height, 70)
    }

    func testTypeToEditUndoRestoresOriginalText() {
        let node = DiagramNode(shape: NodeShape.rectangle.rawValue, x: 10, y: 10, width: 100, height: 50, text: "Original", colorHex: "#FFFFFF")
        let model = makeModel(Diagram(nodes: [node], edges: []))
        model.selectOnly(node: node.id)

        model.beginTypeToEdit(node.id, initialText: "N")
        model.setText(node.id, "New")
        model.endEditing()
        XCTAssertEqual(model.diagram.node(node.id)?.text, "New")

        model.undo()
        XCTAssertEqual(model.diagram.node(node.id)?.text, "Original")

        model.redo()
        XCTAssertEqual(model.diagram.node(node.id)?.text, "New")
    }

    func testEdgeCreationCurveAndStyleUndoRedo() {
        let a = DiagramNode(shape: NodeShape.rectangle.rawValue, x: 0, y: 0, width: 80, height: 40, text: "A", colorHex: "#FFFFFF")
        let b = DiagramNode(shape: NodeShape.rectangle.rawValue, x: 200, y: 0, width: 80, height: 40, text: "B", colorHex: "#FFFFFF")
        let model = makeModel(Diagram(nodes: [a, b], edges: []))

        model.updateDraft(from: a.id, at: CGPoint(x: 240, y: 20))
        model.finishDraft(at: CGPoint(x: 240, y: 20))
        XCTAssertEqual(model.diagram.edges.count, 1)
        let eid = model.diagram.edges[0].id

        model.beginEdgeCurve(eid)
        model.dragEdgeCurve(eid, translation: CGSize(width: 0, height: 35))
        model.endEdgeCurve(eid)
        XCTAssertEqual(model.diagram.edges[0].curveDY, 35)

        model.setDashedForSelectedEdges(true)
        XCTAssertTrue(model.diagram.edges[0].isDashed)

        model.undo()
        XCTAssertFalse(model.diagram.edges[0].isDashed)
        model.undo()
        XCTAssertNil(model.diagram.edges[0].curveDY)
        model.undo()
        XCTAssertTrue(model.diagram.edges.isEmpty)

        model.redo()
        model.redo()
        model.redo()
        XCTAssertEqual(model.diagram.edges.count, 1)
        XCTAssertEqual(model.diagram.edges[0].curveDY, 35)
        XCTAssertTrue(model.diagram.edges[0].isDashed)
    }

    func testColorEditSessionBatchesMultipleTicksIntoOneUndoStep() {
        let node = DiagramNode(shape: NodeShape.rectangle.rawValue, x: 0, y: 0, width: 80, height: 40, text: "", colorHex: "#FFFFFF")
        let model = makeModel(Diagram(nodes: [node], edges: []))
        model.selectOnly(node: node.id)

        model.beginColorEdit()
        model.setColorForSelectedNodes("#FF0000")
        model.setColorForSelectedNodes("#00FF00")
        model.setColorForSelectedNodes("#0000FF")
        model.endColorEdit()

        XCTAssertEqual(model.diagram.node(node.id)?.colorHex, "#0000FF")
        model.undo()
        XCTAssertEqual(model.diagram.node(node.id)?.colorHex, "#FFFFFF")
        XCTAssertFalse(model.canUndo)

        model.redo()
        XCTAssertEqual(model.diagram.node(node.id)?.colorHex, "#0000FF")
    }

    func testGroupAndUngroupUndoRedo() {
        let a = DiagramNode(shape: NodeShape.rectangle.rawValue, x: 0, y: 0, width: 80, height: 40, text: "", colorHex: "#FFFFFF")
        let b = DiagramNode(shape: NodeShape.rectangle.rawValue, x: 100, y: 0, width: 80, height: 40, text: "", colorHex: "#FFFFFF")
        let model = makeModel(Diagram(nodes: [a, b], edges: []))
        model.selectedNodes = [a.id, b.id]

        model.groupSelection()
        let gid = model.diagram.node(a.id)?.groupID
        XCTAssertNotNil(gid)
        XCTAssertEqual(model.diagram.node(b.id)?.groupID, gid)

        model.ungroupSelection()
        XCTAssertNil(model.diagram.node(a.id)?.groupID)

        model.undo()
        XCTAssertEqual(model.diagram.node(a.id)?.groupID, gid)
        model.undo()
        XCTAssertNil(model.diagram.node(a.id)?.groupID)
    }

    func testDuplicateAndCopyPasteUndoRedo() {
        let a = DiagramNode(shape: NodeShape.rectangle.rawValue, x: 0, y: 0, width: 80, height: 40, text: "A", colorHex: "#FFFFFF")
        let model = makeModel(Diagram(nodes: [a], edges: []))
        model.selectOnly(node: a.id)

        model.duplicate(a.id)
        XCTAssertEqual(model.diagram.nodes.count, 2)

        model.copySelection()
        model.pasteClipboard()
        XCTAssertEqual(model.diagram.nodes.count, 3)

        model.undo()
        XCTAssertEqual(model.diagram.nodes.count, 2)
        model.undo()
        XCTAssertEqual(model.diagram.nodes.count, 1)
        XCTAssertEqual(model.selectedNodes, [a.id])
    }

    func testNewActionClearsRedoStack() {
        let model = makeModel()
        model.addNode(.rectangle)
        model.endEditing()
        model.undo()
        XCTAssertTrue(model.canRedo)

        model.addNode(.ellipse)
        model.endEditing()
        XCTAssertFalse(model.canRedo)
    }

    func testAsyncEmbedUpdateDoesNotCreateExtraUndoStep() {
        let model = makeModel()
        let id = model.addEmbed(url: "https://docs.google.com/document/d/ABC/edit", title: nil, text: nil)
        model.updateEmbed(id, title: "Spec", text: "Content")
        XCTAssertEqual(model.diagram.node(id)?.embedTitle, "Spec")

        model.undo()
        XCTAssertTrue(model.diagram.nodes.isEmpty)
    }

    func testHistoryIsCappedAtMaxHistory() {
        let model = makeModel()
        for i in 0..<(WhiteboardModel.maxHistory + 15) {
            model.addTextNode("Node \(i)")
        }
        var undoCount = 0
        while model.canUndo {
            model.undo()
            undoCount += 1
        }
        XCTAssertEqual(undoCount, WhiteboardModel.maxHistory)
    }
}
