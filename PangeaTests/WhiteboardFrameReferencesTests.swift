// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Jan Gehring
//
// This file is part of Pangea. See the LICENSE file for details.

import XCTest
@testable import Pangea

@MainActor
private final class InMemoryWhiteboardStore: WhiteboardStore {
    var notes: [Note] = []

    func fetchWhiteboards() -> [Note] {
        notes
            .filter { $0.noteKind == .whiteboard }
            .sorted { $0.updatedAt > $1.updatedAt }
    }

    func fetchWhiteboard(id: UUID) -> Note? {
        notes.first { $0.id == id }
    }

    func save() {}
}

@MainActor
final class WhiteboardFrameReferencesTests: XCTestCase {
    private func makeWhiteboard(
        title: String,
        diagram: Diagram = .empty,
        in store: InMemoryWhiteboardStore
    ) -> (note: Note, model: WhiteboardModel) {
        let note = Note(positionX: 0, positionY: 0, kind: .whiteboard)
        note.title = title
        note.diagramData = DiagramStore.encode(diagram)
        store.notes.append(note)
        let model = WhiteboardModel(note: note)
        model.whiteboardStore = store
        return (note, model)
    }

    func testDiagramFrameReferencesCodableRoundTripAndBackwardsCompat() throws {
        let ref = DiagramFrameReference(
            sourceWhiteboardID: UUID(),
            sourceFrameID: UUID(),
            x: 320,
            y: 180
        )
        let diagram = Diagram(nodes: [], edges: [], frameReferences: [ref])
        let encoded = DiagramStore.encode(diagram)
        let decoded = DiagramStore.decode(encoded)
        XCTAssertEqual(decoded, diagram)

        // Legacy JSON without "frameReferences" must still decode cleanly.
        let legacyJSON = Data("""
        {"nodes":[],"edges":[]}
        """.utf8)
        let legacyDecoded = DiagramStore.decode(legacyJSON)
        XCTAssertEqual(legacyDecoded.frameReferences, [])
        XCTAssertEqual(legacyDecoded, .empty)
    }

    func testResolveShiftsCoordinatesAndPreventsSelfAndDuplicateReferences() {
        let boardAID = UUID()
        let boardBID = UUID()
        let frameID = UUID()
        let childID = UUID()
        let frame = DiagramNode(
            id: frameID,
            shape: NodeShape.frame.rawValue,
            x: 100,
            y: 100,
            width: 300,
            height: 220,
            text: "Shared",
            colorHex: "#F2F2F7"
        )
        var child = DiagramNode(
            id: childID,
            shape: NodeShape.rectangle.rawValue,
            x: 130,
            y: 150,
            width: 100,
            height: 50,
            text: "Item",
            colorHex: "#FFFFFF"
        )
        child.frameID = frameID
        let edge = DiagramEdge(from: frameID, to: childID, hasArrow: true)
        let diagramA = Diagram(nodes: [frame, child], edges: [edge])

        let validRef = DiagramFrameReference(sourceWhiteboardID: boardAID, sourceFrameID: frameID, x: 400, y: 250)
        let dupRef = DiagramFrameReference(sourceWhiteboardID: boardAID, sourceFrameID: frameID, x: 900, y: 900)
        let selfRef = DiagramFrameReference(sourceWhiteboardID: boardBID, sourceFrameID: UUID(), x: 10, y: 10)
        let localB = Diagram(nodes: [], edges: [], frameReferences: [selfRef, validRef, dupRef])

        let resolved = WhiteboardFrameReferences.resolve(
            local: localB,
            hostWhiteboardID: boardBID,
            lookupSource: { id in
                if id == boardAID { return ("Board A", diagramA) }
                if id == boardBID { return ("Board B", localB) }
                return nil
            }
        )

        XCTAssertEqual(resolved.validReferences, [validRef])
        XCTAssertEqual(resolved.diagram.nodes.count, 2)
        XCTAssertEqual(resolved.diagram.edges.count, 1)

        let shiftedFrame = resolved.diagram.node(frameID)
        XCTAssertEqual(shiftedFrame?.x, 400)
        XCTAssertEqual(shiftedFrame?.y, 250)

        let shiftedChild = resolved.diagram.node(childID)
        XCTAssertEqual(shiftedChild?.x, 430) // 130 + (400 - 100)
        XCTAssertEqual(shiftedChild?.y, 300) // 150 + (250 - 100)
        XCTAssertTrue(resolved.index.isReferencedFrame(frameID))
        XCTAssertTrue(resolved.index.isReferencedNode(childID))
        XCTAssertEqual(resolved.index.byFrameID[frameID]?.sourceWhiteboardTitle, "Board A")
    }

    func testBidirectionalEditingAndLiveSyncAcrossModels() throws {
        let store = InMemoryWhiteboardStore()

        let frame = DiagramNode(
            shape: NodeShape.frame.rawValue,
            x: 100,
            y: 120,
            width: 360,
            height: 260,
            text: "Sprint",
            colorHex: "#F2F2F7"
        )
        var child = DiagramNode(
            shape: NodeShape.rectangle.rawValue,
            x: 140,
            y: 170,
            width: 120,
            height: 60,
            text: "Task 1",
            colorHex: "#FFFFFF"
        )
        child.frameID = frame.id
        let unrelated = DiagramNode(
            shape: NodeShape.frame.rawValue,
            x: 700,
            y: 100,
            width: 240,
            height: 180,
            text: "Unrelated",
            colorHex: "#F2F2F7"
        )

        let (noteA, modelA) = makeWhiteboard(
            title: "Board A",
            diagram: Diagram(nodes: [frame, child, unrelated], edges: []),
            in: store
        )
        let (noteB, modelB) = makeWhiteboard(title: "Board B", diagram: .empty, in: store)

        XCTAssertTrue(modelB.addFrameReference(
            sourceWhiteboardID: noteA.id,
            sourceFrameID: frame.id,
            at: CGPoint(x: 680, y: 630) // top-left = (500, 500)
        ))
        XCTAssertEqual(modelB.diagram.node(frame.id)?.x, 500)
        XCTAssertEqual(modelB.diagram.node(frame.id)?.y, 500)
        XCTAssertEqual(modelB.diagram.node(child.id)?.x, 540)
        XCTAssertEqual(modelB.diagram.node(child.id)?.y, 550)

        // 1. Edit child text, color, and size on B -> A updates live, A's frame origin stays (100, 120).
        modelB.beginEditing(child.id)
        modelB.setText(child.id, "Updated from B")
        modelB.endEditing()

        modelB.selectOnly(node: frame.id)
        modelB.setColorForSelectedNodes("#93C5FD")
        modelB.setBorderWidthForSelectedNodes(4)
        modelB.beginResize(frame.id)
        modelB.resize(frame.id, translation: CGSize(width: 40, height: 20))
        modelB.endResize(frame.id)

        XCTAssertEqual(modelA.diagram.node(child.id)?.text, "Updated from B")
        XCTAssertEqual(modelA.diagram.node(frame.id)?.colorHex, "#93C5FD")
        XCTAssertEqual(modelA.diagram.node(frame.id)?.resolvedBorderWidth, 4)
        XCTAssertEqual(modelA.diagram.node(frame.id)?.width, 400)
        XCTAssertEqual(modelA.diagram.node(frame.id)?.height, 280)
        XCTAssertEqual(modelA.diagram.node(frame.id)?.x, 100)
        XCTAssertEqual(modelA.diagram.node(frame.id)?.y, 120)
        XCTAssertEqual(modelA.diagram.node(unrelated.id)?.text, "Unrelated")

        // 2. Edit on A -> B updates live at B's own placement.
        modelA.beginEditing(child.id)
        modelA.setText(child.id, "Updated from A")
        modelA.endEditing()
        XCTAssertEqual(modelB.diagram.node(child.id)?.text, "Updated from A")
        XCTAssertEqual(modelB.diagram.node(frame.id)?.x, 500)
        XCTAssertEqual(modelB.diagram.node(frame.id)?.y, 500)

        // 3. Move referenced frame on B (even pushing into negative coordinates so shiftContentIntoBounds runs)
        //    -> B updates its reference origin, A stays completely untouched.
        modelB.selectOnly(node: frame.id)
        modelB.beginGroupDrag()
        modelB.groupDrag(translation: CGSize(width: -550, height: -550))
        modelB.endGroupDrag()

        XCTAssertEqual(modelB.diagram.node(frame.id)?.x, 0)
        XCTAssertEqual(modelB.diagram.node(frame.id)?.y, 0)
        XCTAssertEqual(modelA.diagram.node(frame.id)?.x, 100)
        XCTAssertEqual(modelA.diagram.node(frame.id)?.y, 120)
        XCTAssertEqual(modelA.diagram.node(child.id)?.x, 140)
        XCTAssertEqual(modelA.diagram.node(child.id)?.y, 170)

        // Check persisted localDiagram of B doesn't duplicate A's nodes.
        let persistedB = DiagramStore.decode(noteB.diagramData)
        XCTAssertTrue(persistedB.nodes.isEmpty)
        XCTAssertEqual(persistedB.frameReferences.count, 1)
    }

    func testDragLocalNodeIntoReferencedFrameAndOutAgain() throws {
        let store = InMemoryWhiteboardStore()

        let frame = DiagramNode(
            shape: NodeShape.frame.rawValue,
            x: 100,
            y: 100,
            width: 400,
            height: 300,
            text: "Shared",
            colorHex: "#F2F2F7"
        )
        var childA = DiagramNode(
            shape: NodeShape.rectangle.rawValue,
            x: 140,
            y: 140,
            width: 100,
            height: 60,
            text: "A-Child",
            colorHex: "#FFFFFF"
        )
        childA.frameID = frame.id

        let (noteA, modelA) = makeWhiteboard(
            title: "Board A",
            diagram: Diagram(nodes: [frame, childA], edges: []),
            in: store
        )

        let localInsideTarget = DiagramNode(
            shape: NodeShape.rectangle.rawValue,
            x: 1100,
            y: 500,
            width: 100,
            height: 60,
            text: "Dragged In",
            colorHex: "#FFFFFF"
        )
        let localAnchor = DiagramNode(
            shape: NodeShape.rectangle.rawValue,
            x: 1200,
            y: 900,
            width: 100,
            height: 60,
            text: "Local Anchor",
            colorHex: "#FFFFFF"
        )
        let edgeToAnchor = DiagramEdge(from: localInsideTarget.id, to: localAnchor.id)
        let (noteB, modelB) = makeWhiteboard(
            title: "Board B",
            diagram: Diagram(nodes: [localInsideTarget, localAnchor], edges: [edgeToAnchor]),
            in: store
        )

        XCTAssertTrue(modelB.addFrameReference(
            sourceWhiteboardID: noteA.id,
            sourceFrameID: frame.id,
            at: CGPoint(x: 700, y: 650) // top-left = (500, 500), spans 500..900 x 500..800
        ))

        // Connect localInsideTarget -> childA while still outside.
        modelB.updateDraft(from: localInsideTarget.id, at: CGPoint(x: 590, y: 570))
        modelB.finishDraft(at: CGPoint(x: 590, y: 570))
        XCTAssertEqual(modelB.diagram.edges.count, 2)
        // Before drag-in, edge to childA stays local on B, not yet on A.
        XCTAssertEqual(modelA.diagram.edges.count, 0)

        // Drag localInsideTarget into the referenced frame at (700, 620).
        modelB.selectOnly(node: localInsideTarget.id)
        modelB.beginGroupDrag()
        modelB.groupDrag(translation: CGSize(width: -400, height: 120)) // x: 700, y: 620 -> center (750, 650) inside 500..900 x 500..800
        modelB.endGroupDrag()

        // Now localInsideTarget belongs to A (at A's coordinates: x = 700 - 400 = 300, y = 620 - 400 = 220).
        XCTAssertEqual(modelA.diagram.node(localInsideTarget.id)?.frameID, frame.id)
        XCTAssertEqual(modelA.diagram.node(localInsideTarget.id)?.x, 300)
        XCTAssertEqual(modelA.diagram.node(localInsideTarget.id)?.y, 220)
        // Edge between localInsideTarget and childA moved into A; edge to localAnchor stayed on B.
        XCTAssertEqual(modelA.diagram.edges.count, 1)
        XCTAssertEqual(DiagramStore.decode(noteB.diagramData).nodes.map(\.id), [localAnchor.id])
        XCTAssertEqual(DiagramStore.decode(noteB.diagramData).edges.map(\.id), [edgeToAnchor.id])

        // Place a sticky note directly inside the referenced frame on B -> created on A!
        modelB.selectStickyColor("#FDE68A", enterPlacementMode: true)
        modelB.placeStickyNote(at: CGPoint(x: 650, y: 650))
        let sticky = try XCTUnwrap(modelA.diagram.nodes.first { $0.nodeShape == .stickyNote })
        XCTAssertEqual(sticky.frameID, frame.id)

        // Drag childA OUT of the referenced frame onto B's canvas (x: 1100, y: 600).
        modelB.selectOnly(node: childA.id)
        modelB.beginGroupDrag()
        modelB.groupDrag(translation: CGSize(width: 560, height: 60)) // from (540, 540) to (1100, 600)
        modelB.endGroupDrag()

        // childA is removed from A and becomes a local node on B; edge to localInsideTarget is preserved on B!
        XCTAssertNil(modelA.diagram.node(childA.id))
        XCTAssertEqual(modelA.diagram.edges.count, 0)
        XCTAssertNotNil(modelB.diagram.node(childA.id))
        XCTAssertNil(modelB.diagram.node(childA.id)?.frameID)
        XCTAssertEqual(modelB.diagram.edges.count, 2)
    }

    func testDeleteReferencedFrameOnBRemovesOnlyReferenceWhileDeletingChildSyncsToA() throws {
        let store = InMemoryWhiteboardStore()

        let frame = DiagramNode(
            shape: NodeShape.frame.rawValue,
            x: 100,
            y: 100,
            width: 300,
            height: 200,
            text: "Frame",
            colorHex: "#F2F2F7"
        )
        var child1 = DiagramNode(shape: NodeShape.rectangle.rawValue, x: 120, y: 140, width: 80, height: 40, text: "One", colorHex: "#FFFFFF")
        child1.frameID = frame.id
        var child2 = DiagramNode(shape: NodeShape.rectangle.rawValue, x: 220, y: 140, width: 80, height: 40, text: "Two", colorHex: "#FFFFFF")
        child2.frameID = frame.id

        let (noteA, modelA) = makeWhiteboard(
            title: "Board A",
            diagram: Diagram(nodes: [frame, child1, child2], edges: []),
            in: store
        )
        let (_, modelB) = makeWhiteboard(title: "Board B", diagram: .empty, in: store)

        XCTAssertTrue(modelB.addFrameReference(
            sourceWhiteboardID: noteA.id,
            sourceFrameID: frame.id,
            at: CGPoint(x: 650, y: 600)
        ))

        // Delete single child1 from B -> removed from A too!
        modelB.selectOnly(node: child1.id)
        modelB.deleteSelection()
        XCTAssertNil(modelA.diagram.node(child1.id))
        XCTAssertNotNil(modelA.diagram.node(child2.id))

        // Marquee-select frame + child2 on B and delete -> removes ONLY the reference on B, leaving A intact!
        modelB.selectInMarquee(CGRect(x: 450, y: 450, width: 400, height: 300))
        XCTAssertTrue(modelB.selectedNodes.contains(frame.id))
        XCTAssertTrue(modelB.selectedNodes.contains(child2.id))
        modelB.deleteSelection()

        XCTAssertTrue(modelB.diagram.nodes.isEmpty)
        XCTAssertNotNil(modelA.diagram.node(frame.id))
        XCTAssertNotNil(modelA.diagram.node(child2.id))
    }

    func testDeletingSourceFrameOrSourceWhiteboardAutoDetachesReferencesOnOtherBoards() throws {
        let store = InMemoryWhiteboardStore()

        let frame1 = DiagramNode(shape: NodeShape.frame.rawValue, x: 100, y: 100, width: 300, height: 200, text: "F1", colorHex: "#F2F2F7")
        var child1 = DiagramNode(shape: NodeShape.rectangle.rawValue, x: 130, y: 140, width: 90, height: 40, text: "C1", colorHex: "#FFFFFF")
        child1.frameID = frame1.id

        let frame2 = DiagramNode(shape: NodeShape.frame.rawValue, x: 500, y: 100, width: 300, height: 200, text: "F2", colorHex: "#F2F2F7")
        var child2 = DiagramNode(shape: NodeShape.rectangle.rawValue, x: 530, y: 140, width: 90, height: 40, text: "C2", colorHex: "#FFFFFF")
        child2.frameID = frame2.id

        let (noteA, modelA) = makeWhiteboard(
            title: "Board A",
            diagram: Diagram(nodes: [frame1, child1, frame2, child2], edges: []),
            in: store
        )

        let localB = DiagramNode(shape: NodeShape.rectangle.rawValue, x: 900, y: 500, width: 80, height: 40, text: "Local B", colorHex: "#FFFFFF")
        let crossEdge = DiagramEdge(from: child1.id, to: localB.id)
        let (noteB, modelB) = makeWhiteboard(
            title: "Board B",
            diagram: Diagram(nodes: [localB], edges: [crossEdge]),
            in: store
        )

        XCTAssertTrue(modelB.addFrameReference(
            sourceWhiteboardID: noteA.id,
            sourceFrameID: frame1.id,
            at: CGPoint(x: 350, y: 300) // top-left (200, 200)
        ))
        XCTAssertTrue(modelB.addFrameReference(
            sourceWhiteboardID: noteA.id,
            sourceFrameID: frame2.id,
            at: CGPoint(x: 750, y: 300) // top-left (600, 200)
        ))

        // Delete frame1 on A -> automatically detaches frame1 into a local copy on B!
        modelA.selectOnly(node: frame1.id)
        modelA.deleteSelection()

        let persistedB = DiagramStore.decode(noteB.diagramData)
        XCTAssertEqual(persistedB.frameReferences.map(\.sourceFrameID), [frame2.id])
        let detachedF1 = try XCTUnwrap(modelB.diagram.nodes.first { $0.isFrame && $0.text == "F1" })
        XCTAssertNotEqual(detachedF1.id, frame1.id)
        XCTAssertEqual(detachedF1.x, 200)
        XCTAssertEqual(detachedF1.y, 200)
        let detachedC1 = try XCTUnwrap(modelB.diagram.nodes.first { $0.text == "C1" })
        XCTAssertEqual(detachedC1.frameID, detachedF1.id)
        XCTAssertEqual(detachedC1.x, 230)
        XCTAssertEqual(detachedC1.y, 240)
        // Cross-boundary edge on B was remapped to the detached copy's new UUID!
        XCTAssertTrue(modelB.diagram.edges.contains { $0.from == detachedC1.id && $0.to == localB.id })

        // Now delete Whiteboard A entirely -> frame2 on B auto-detaches too!
        WhiteboardReferenceSync.detachReferences(
            toSourceWhiteboard: noteA.id,
            frameIDs: nil,
            in: store,
            senderID: UUID()
        )
        let finalB = DiagramStore.decode(noteB.diagramData)
        XCTAssertTrue(finalB.frameReferences.isEmpty)
        XCTAssertNotNil(modelB.diagram.nodes.first { $0.isFrame && $0.text == "F2" })
        XCTAssertNotNil(modelB.diagram.nodes.first { $0.text == "C2" })
    }

    func testManualDetachCopyAsReferencePasteAndNoSelfReference() throws {
        let store = InMemoryWhiteboardStore()

        let frame = DiagramNode(shape: NodeShape.frame.rawValue, x: 100, y: 100, width: 260, height: 180, text: "Reusable", colorHex: "#F2F2F7")
        var child = DiagramNode(shape: NodeShape.rectangle.rawValue, x: 120, y: 140, width: 100, height: 40, text: "Node", colorHex: "#FFFFFF")
        child.frameID = frame.id

        let (noteA, modelA) = makeWhiteboard(title: "A", diagram: Diagram(nodes: [frame, child], edges: []), in: store)
        let (_, modelB) = makeWhiteboard(title: "B", diagram: .empty, in: store)
        let (noteC, modelC) = makeWhiteboard(title: "C", diagram: .empty, in: store)

        // Copy frame as reference on A and paste onto B.
        modelA.copyFrameReference(frame.id)
        modelB.pasteClipboard()
        XCTAssertTrue(modelB.referenceIndex.isReferencedFrame(frame.id))

        // Copy the referenced frame from B and paste onto C -> resolves to canonical source A!
        modelB.copyFrameReference(frame.id)
        modelC.pasteClipboard()
        XCTAssertTrue(modelC.referenceIndex.isReferencedFrame(frame.id))
        let persistedC = DiagramStore.decode(noteC.diagramData)
        XCTAssertEqual(persistedC.frameReferences.first?.sourceWhiteboardID, noteA.id)

        // Pasting onto A itself must not create a self-reference.
        modelA.pasteClipboard()
        XCTAssertTrue(DiagramStore.decode(noteA.diagramData).frameReferences.isEmpty)

        // Manual detach on B turns it into a local copy with fresh IDs.
        let detachedID = modelB.detachFrameReference(frame.id)
        XCTAssertNotNil(detachedID)
        XCTAssertFalse(modelB.referenceIndex.isReferencedFrame(frame.id))
        XCTAssertEqual(modelB.diagram.node(detachedID!)?.text, "Reusable")
    }

    func testUndoRedoOnReferencedFrameDoesNotClobberUnrelatedFramesOnSource() throws {
        let store = InMemoryWhiteboardStore()

        let frame = DiagramNode(shape: NodeShape.frame.rawValue, x: 100, y: 100, width: 300, height: 200, text: "Shared", colorHex: "#F2F2F7")
        var child = DiagramNode(shape: NodeShape.rectangle.rawValue, x: 120, y: 140, width: 100, height: 40, text: "Original", colorHex: "#FFFFFF")
        child.frameID = frame.id
        let otherFrame = DiagramNode(shape: NodeShape.frame.rawValue, x: 600, y: 100, width: 250, height: 180, text: "Other v1", colorHex: "#F2F2F7")

        let (noteA, modelA) = makeWhiteboard(
            title: "A",
            diagram: Diagram(nodes: [frame, child, otherFrame], edges: []),
            in: store
        )
        let (_, modelB) = makeWhiteboard(title: "B", diagram: .empty, in: store)

        XCTAssertTrue(modelB.addFrameReference(sourceWhiteboardID: noteA.id, sourceFrameID: frame.id))

        // Edit shared child on B.
        modelB.beginEditing(child.id)
        modelB.setText(child.id, "Edited on B")
        modelB.endEditing()
        XCTAssertEqual(modelA.diagram.node(child.id)?.text, "Edited on B")

        // Meanwhile edit unrelated otherFrame directly on A.
        modelA.beginEditing(otherFrame.id)
        modelA.setText(otherFrame.id, "Other v2")
        modelA.endEditing()

        // Undo on B reverts shared child on A WITHOUT overwriting otherFrame ("Other v2").
        modelB.undo()
        XCTAssertEqual(modelA.diagram.node(child.id)?.text, "Original")
        XCTAssertEqual(modelA.diagram.node(otherFrame.id)?.text, "Other v2")

        // Redo on B restores the edit on A.
        modelB.redo()
        XCTAssertEqual(modelA.diagram.node(child.id)?.text, "Edited on B")
        XCTAssertEqual(modelA.diagram.node(otherFrame.id)?.text, "Other v2")
    }

    func testDescribeDiagramIncludesResolvedReferencedFrameAndChildren() throws {
        let store = InMemoryWhiteboardStore()

        let frame = DiagramNode(shape: NodeShape.frame.rawValue, x: 100, y: 100, width: 300, height: 200, text: "Architecture", colorHex: "#F2F2F7")
        var child = DiagramNode(shape: NodeShape.rectangle.rawValue, x: 120, y: 140, width: 100, height: 40, text: "API Gateway", colorHex: "#FFFFFF")
        child.frameID = frame.id

        let (noteA, _) = makeWhiteboard(title: "System", diagram: Diagram(nodes: [frame, child], edges: []), in: store)
        let (_, modelB) = makeWhiteboard(title: "Overview", diagram: .empty, in: store)

        XCTAssertTrue(modelB.addFrameReference(sourceWhiteboardID: noteA.id, sourceFrameID: frame.id))
        let summary = modelB.describeDiagram()
        XCTAssertTrue(summary.contains("Architecture"))
        XCTAssertTrue(summary.contains("API Gateway"))
    }

    func testAvailableFramesCatalogAndGroupingOwnerConstraints() throws {
        let store = InMemoryWhiteboardStore()

        let frame = DiagramNode(shape: NodeShape.frame.rawValue, x: 100, y: 100, width: 300, height: 200, text: "Shared", colorHex: "#93C5FD")
        var c1 = DiagramNode(shape: NodeShape.rectangle.rawValue, x: 120, y: 130, width: 80, height: 40, text: "C1", colorHex: "#FFFFFF")
        var c2 = DiagramNode(shape: NodeShape.rectangle.rawValue, x: 220, y: 130, width: 80, height: 40, text: "C2", colorHex: "#FFFFFF")
        c1.frameID = frame.id
        c2.frameID = frame.id

        let (noteA, modelA) = makeWhiteboard(title: "Board A", diagram: Diagram(nodes: [frame, c1, c2], edges: []), in: store)
        let localB = DiagramNode(shape: NodeShape.rectangle.rawValue, x: 100, y: 100, width: 80, height: 40, text: "Local", colorHex: "#FFFFFF")
        let (_, modelB) = makeWhiteboard(title: "Board B", diagram: Diagram(nodes: [localB], edges: []), in: store)

        let beforeLink = modelB.availableFramesToReference()
        XCTAssertEqual(beforeLink.count, 1)
        XCTAssertEqual(beforeLink.first?.id, noteA.id)
        XCTAssertEqual(beforeLink.first?.frames.first?.childCount, 2)
        XCTAssertEqual(beforeLink.first?.frames.first?.isAlreadyReferenced, false)

        XCTAssertTrue(modelB.addFrameReference(sourceWhiteboardID: noteA.id, sourceFrameID: frame.id))

        let afterLink = modelB.availableFramesToReference()
        XCTAssertEqual(afterLink.first?.frames.first?.isAlreadyReferenced, true)

        // Grouping inside the same referenced frame is allowed and syncs to A.
        modelB.selectedNodes = [c1.id, c2.id]
        XCTAssertTrue(modelB.canGroup)
        modelB.groupSelection()
        XCTAssertNotNil(modelA.diagram.node(c1.id)?.groupID)
        XCTAssertEqual(modelA.diagram.node(c1.id)?.groupID, modelA.diagram.node(c2.id)?.groupID)

        // Mixing local and referenced nodes blocks grouping.
        modelB.selectedNodes = [c1.id, localB.id]
        XCTAssertFalse(modelB.canGroup)
    }

    func testReferencingFrameWithNestedSubFramesSyncsUndoRedoAndDetaches() throws {
        let store = InMemoryWhiteboardStore()

        let outer = DiagramNode(shape: NodeShape.frame.rawValue, x: 100, y: 100, width: 500, height: 400, text: "Outer", colorHex: "#F2F2F7")
        var inner = DiagramNode(shape: NodeShape.frame.rawValue, x: 140, y: 150, width: 280, height: 220, text: "Inner", colorHex: "#FFFFFF")
        inner.frameID = outer.id
        var leaf = DiagramNode(shape: NodeShape.rectangle.rawValue, x: 170, y: 190, width: 100, height: 50, text: "Leaf", colorHex: "#FFFFFF")
        leaf.frameID = inner.id
        let innerEdge = DiagramEdge(from: inner.id, to: leaf.id, hasArrow: true)

        let (noteA, modelA) = makeWhiteboard(
            title: "Source",
            diagram: Diagram(nodes: [outer, inner, leaf], edges: [innerEdge]),
            in: store
        )
        let (noteB, modelB) = makeWhiteboard(title: "Host", diagram: .empty, in: store)

        XCTAssertTrue(modelB.addFrameReference(
            sourceWhiteboardID: noteA.id,
            sourceFrameID: outer.id,
            at: CGPoint(x: 750, y: 700) // top-left = (500, 500) -> dx = +400, dy = +400
        ))

        XCTAssertEqual(modelB.diagram.node(inner.id)?.frameID, outer.id)
        XCTAssertEqual(modelB.diagram.node(inner.id)?.x, 540)
        XCTAssertEqual(modelB.diagram.node(inner.id)?.y, 550)
        XCTAssertEqual(modelB.diagram.node(leaf.id)?.frameID, inner.id)
        XCTAssertEqual(modelB.diagram.node(leaf.id)?.x, 570)
        XCTAssertEqual(modelB.diagram.node(leaf.id)?.y, 590)
        XCTAssertTrue(modelB.referenceIndex.isReferencedFrame(outer.id))
        XCTAssertFalse(modelB.referenceIndex.isReferencedFrame(inner.id))
        XCTAssertTrue(modelB.referenceIndex.isReferencedNode(inner.id))
        XCTAssertTrue(modelB.referenceIndex.isReferencedNode(leaf.id))

        // Edit nested sub-frame & grandchild on B -> syncs to A.
        modelB.beginEditing(inner.id)
        modelB.setText(inner.id, "Inner v2")
        modelB.endEditing()
        modelB.beginEditing(leaf.id)
        modelB.setText(leaf.id, "Leaf v2")
        modelB.endEditing()
        XCTAssertEqual(modelA.diagram.node(inner.id)?.text, "Inner v2")
        XCTAssertEqual(modelA.diagram.node(leaf.id)?.text, "Leaf v2")

        // Drag outer referenced frame on B -> inner & leaf move on B, A coordinates stay untouched.
        modelB.selectOnly(node: outer.id)
        modelB.beginGroupDrag()
        modelB.groupDrag(translation: CGSize(width: 100, height: 50))
        modelB.endGroupDrag()
        XCTAssertEqual(modelB.diagram.node(inner.id)?.x, 640)
        XCTAssertEqual(modelB.diagram.node(leaf.id)?.x, 670)
        XCTAssertEqual(modelA.diagram.node(inner.id)?.x, 140)
        XCTAssertEqual(modelA.diagram.node(leaf.id)?.x, 170)

        // Undo/redo on B works cleanly across nested structure.
        modelB.undo()
        XCTAssertEqual(modelB.diagram.node(outer.id)?.x, 500)
        XCTAssertEqual(modelB.diagram.node(leaf.id)?.x, 570)
        modelB.redo()
        XCTAssertEqual(modelB.diagram.node(outer.id)?.x, 600)
        XCTAssertEqual(modelB.diagram.node(leaf.id)?.x, 670)

        // Detach preserves nested hierarchy with fresh UUIDs.
        let detachedOuterID = try XCTUnwrap(modelB.detachFrameReference(outer.id))
        XCTAssertNotEqual(detachedOuterID, outer.id)
        let detachedInner = try XCTUnwrap(modelB.diagram.nodes.first { $0.isFrame && $0.text == "Inner v2" })
        XCTAssertNotEqual(detachedInner.id, inner.id)
        XCTAssertEqual(detachedInner.frameID, detachedOuterID)
        let detachedLeaf = try XCTUnwrap(modelB.diagram.nodes.first { $0.text == "Leaf v2" })
        XCTAssertNotEqual(detachedLeaf.id, leaf.id)
        XCTAssertEqual(detachedLeaf.frameID, detachedInner.id)
        XCTAssertTrue(modelB.diagram.edges.contains { $0.from == detachedInner.id && $0.to == detachedLeaf.id })
        XCTAssertTrue(DiagramStore.decode(noteB.diagramData).frameReferences.isEmpty)
    }

    func testDirectReferenceToNestedSubFramePreservesParentOnSourceBoard() throws {
        let store = InMemoryWhiteboardStore()

        let outer = DiagramNode(shape: NodeShape.frame.rawValue, x: 100, y: 100, width: 500, height: 400, text: "Outer", colorHex: "#F2F2F7")
        var inner = DiagramNode(shape: NodeShape.frame.rawValue, x: 140, y: 150, width: 280, height: 220, text: "Inner", colorHex: "#FFFFFF")
        inner.frameID = outer.id
        var leaf = DiagramNode(shape: NodeShape.rectangle.rawValue, x: 170, y: 190, width: 100, height: 50, text: "Leaf", colorHex: "#FFFFFF")
        leaf.frameID = inner.id

        let (noteA, modelA) = makeWhiteboard(
            title: "Source",
            diagram: Diagram(nodes: [outer, inner, leaf], edges: []),
            in: store
        )
        let (_, modelB) = makeWhiteboard(title: "Host", diagram: .empty, in: store)

        XCTAssertTrue(modelB.addFrameReference(
            sourceWhiteboardID: noteA.id,
            sourceFrameID: inner.id,
            at: CGPoint(x: 440, y: 410) // top-left (300, 300)
        ))
        XCTAssertNil(modelB.diagram.node(inner.id)?.frameID)
        XCTAssertEqual(modelB.diagram.node(leaf.id)?.frameID, inner.id)

        // Editing inner on B must keep inner.frameID == outer.id on A.
        modelB.beginEditing(inner.id)
        modelB.setText(inner.id, "Inner Renamed")
        modelB.endEditing()

        XCTAssertEqual(modelA.diagram.node(inner.id)?.text, "Inner Renamed")
        XCTAssertEqual(modelA.diagram.node(inner.id)?.frameID, outer.id)
    }

    func testReferencedFrameNestedInsideLocalFrameAndNoRefInRef() throws {
        let store = InMemoryWhiteboardStore()

        let shared = DiagramNode(shape: NodeShape.frame.rawValue, x: 100, y: 100, width: 260, height: 180, text: "Shared", colorHex: "#93C5FD")
        var sharedChild = DiagramNode(shape: NodeShape.rectangle.rawValue, x: 130, y: 140, width: 100, height: 50, text: "Item", colorHex: "#FFFFFF")
        sharedChild.frameID = shared.id
        let shared2 = DiagramNode(shape: NodeShape.frame.rawValue, x: 500, y: 100, width: 600, height: 500, text: "Big Shared", colorHex: "#FDE68A")

        let (noteA, modelA) = makeWhiteboard(
            title: "Source",
            diagram: Diagram(nodes: [shared, sharedChild, shared2], edges: []),
            in: store
        )

        let localOuter = DiagramNode(shape: NodeShape.frame.rawValue, x: 200, y: 200, width: 600, height: 500, text: "Local Outer", colorHex: "#F2F2F7")
        let (noteB, modelB) = makeWhiteboard(
            title: "Host",
            diagram: Diagram(nodes: [localOuter], edges: []),
            in: store
        )

        // Place shared completely inside localOuter -> nested into localOuter on B, source A stays root.
        XCTAssertTrue(modelB.addFrameReference(
            sourceWhiteboardID: noteA.id,
            sourceFrameID: shared.id,
            at: CGPoint(x: 430, y: 390) // top-left (300, 300), size 260x180 -> fits inside (200..800, 200..700)
        ))
        XCTAssertEqual(modelB.diagram.node(shared.id)?.frameID, localOuter.id)
        XCTAssertEqual(DiagramStore.decode(noteB.diagramData).frameReferences.first?.frameID, localOuter.id)
        XCTAssertNil(modelA.diagram.node(shared.id)?.frameID)

        // Drag localOuter -> shared and sharedChild move with it, source A unchanged!
        modelB.selectOnly(node: localOuter.id)
        modelB.beginGroupDrag()
        modelB.groupDrag(translation: CGSize(width: 80, height: 40))
        modelB.endGroupDrag()
        XCTAssertEqual(modelB.diagram.node(shared.id)?.x, 380)
        XCTAssertEqual(modelB.diagram.node(sharedChild.id)?.x, 410)
        XCTAssertEqual(modelA.diagram.node(shared.id)?.x, 100)

        // Add shared2 surrounding shared on B; dragging shared over shared2 must NOT nest ref-in-ref.
        XCTAssertTrue(modelB.addFrameReference(
            sourceWhiteboardID: noteA.id,
            sourceFrameID: shared2.id,
            at: CGPoint(x: 1300, y: 450) // top-left (1000, 200), size 600x500
        ))
        modelB.selectOnly(node: shared.id)
        modelB.beginGroupDrag()
        modelB.groupDrag(translation: CGSize(width: 720, height: -40)) // moves to (1100, 300), inside shared2's rect
        modelB.endGroupDrag()
        XCTAssertNil(modelB.diagram.node(shared.id)?.frameID)

        // Drag shared back inside localOuter, then detach -> preserves localOuter as parent.
        modelB.selectOnly(node: shared.id)
        modelB.beginGroupDrag()
        modelB.groupDrag(translation: CGSize(width: -720, height: 40)) // back to (380, 340) inside localOuter (280..880, 240..740)
        modelB.endGroupDrag()
        XCTAssertEqual(modelB.diagram.node(shared.id)?.frameID, localOuter.id)

        let detachedID = try XCTUnwrap(modelB.detachFrameReference(shared.id))
        XCTAssertEqual(modelB.diagram.node(detachedID)?.frameID, localOuter.id)

        // Delete localOuter -> detachedID becomes root (nil).
        modelB.selectOnly(node: localOuter.id)
        modelB.deleteSelection()
        XCTAssertNil(modelB.diagram.node(detachedID)?.frameID)
    }

    func testDragLocalFrameIntoReferencedFrameAndBackOutAndOverlappingCatalogChecks() throws {
        let store = InMemoryWhiteboardStore()

        let refOuter = DiagramNode(shape: NodeShape.frame.rawValue, x: 100, y: 100, width: 600, height: 500, text: "Ref Outer", colorHex: "#F2F2F7")
        var refSub = DiagramNode(shape: NodeShape.frame.rawValue, x: 140, y: 150, width: 200, height: 150, text: "Ref Sub", colorHex: "#FFFFFF")
        refSub.frameID = refOuter.id

        let (noteA, modelA) = makeWhiteboard(
            title: "Source",
            diagram: Diagram(nodes: [refOuter, refSub], edges: []),
            in: store
        )

        let localSub = DiagramNode(shape: NodeShape.frame.rawValue, x: 1000, y: 100, width: 220, height: 160, text: "Local Sub", colorHex: "#FFFFFF")
        var localLeaf = DiagramNode(shape: NodeShape.rectangle.rawValue, x: 1030, y: 140, width: 80, height: 40, text: "Local Leaf", colorHex: "#FFFFFF")
        localLeaf.frameID = localSub.id
        let (_, modelB) = makeWhiteboard(
            title: "Host",
            diagram: Diagram(nodes: [localSub, localLeaf], edges: []),
            in: store
        )

        XCTAssertTrue(modelB.addFrameReference(
            sourceWhiteboardID: noteA.id,
            sourceFrameID: refOuter.id,
            at: CGPoint(x: 400, y: 350) // top-left (100, 100), spans 100..700 x 100..600
        ))

        // Overlapping ancestor/descendant references are blocked in catalog and addFrameReference.
        let catalog = modelB.availableFramesToReference()
        let items = try XCTUnwrap(catalog.first?.frames)
        XCTAssertEqual(items.first(where: { $0.id == refOuter.id })?.isAlreadyReferenced, true)
        XCTAssertEqual(items.first(where: { $0.id == refSub.id })?.isAlreadyReferenced, true)
        XCTAssertFalse(modelB.addFrameReference(sourceWhiteboardID: noteA.id, sourceFrameID: refSub.id))

        // Drag localSub (with localLeaf) completely into refOuter -> moves onto Source A!
        modelB.selectOnly(node: localSub.id)
        modelB.beginGroupDrag()
        modelB.groupDrag(translation: CGSize(width: -600, height: 220)) // (400, 320), fits inside 100..700 x 100..600
        modelB.endGroupDrag()

        XCTAssertEqual(modelA.diagram.node(localSub.id)?.frameID, refOuter.id)
        XCTAssertEqual(modelA.diagram.node(localLeaf.id)?.frameID, localSub.id)

        // Drag localSub back out onto B's canvas -> removed from A, becomes local on B again!
        modelB.selectOnly(node: localSub.id)
        modelB.beginGroupDrag()
        modelB.groupDrag(translation: CGSize(width: 600, height: -220)) // back to (1000, 100)
        modelB.endGroupDrag()

        XCTAssertNil(modelA.diagram.node(localSub.id))
        XCTAssertNil(modelA.diagram.node(localLeaf.id))
        XCTAssertNotNil(modelB.diagram.node(localSub.id))
        XCTAssertNil(modelB.diagram.node(localSub.id)?.frameID)
        XCTAssertEqual(modelB.diagram.node(localLeaf.id)?.frameID, localSub.id)
    }
}
