// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Jan Gehring
//
// This file is part of Pangea. See the LICENSE file for details.

import XCTest
import AppKit
@testable import Pangea

@MainActor
final class WhiteboardPanTests: XCTestCase {
    private func makeCanvasFixture(
        diagram: Diagram = .empty,
        windowSize: CGSize = CGSize(width: 800, height: 600),
        initialOrigin: NSPoint = NSPoint(x: 1000, y: 1000)
    ) -> (
        window: NSWindow,
        scrollView: ZoomingScrollView,
        canvas: DiagramCanvasView,
        model: WhiteboardModel
    ) {
        let note = Note(positionX: 0, positionY: 0, kind: .whiteboard)
        if !diagram.nodes.isEmpty || !diagram.edges.isEmpty {
            note.diagramData = DiagramStore.encode(diagram)
        }
        let model = WhiteboardModel(note: note)
        let window = NSWindow(
            contentRect: NSRect(origin: CGPoint(x: 100, y: 100), size: windowSize),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        let scrollView = ZoomingScrollView(frame: NSRect(origin: .zero, size: windowSize))
        scrollView.allowsMagnification = true
        scrollView.minMagnification = WhiteboardModel.minMagnification
        scrollView.maxMagnification = WhiteboardModel.maxMagnification

        let canvas = DiagramCanvasView(model: model)
        canvas.frame = CGRect(origin: .zero, size: model.documentSize)
        scrollView.documentView = canvas
        model.scrollView = scrollView
        model.canvasView = canvas

        window.contentView = scrollView
        window.layoutIfNeeded()
        scrollView.contentView.scroll(to: initialOrigin)
        scrollView.reflectScrolledClipView(scrollView.contentView)
        model.syncFromScrollView()
        return (window, scrollView, canvas, model)
    }

    private func mouseEvent(
        _ type: NSEvent.EventType,
        atWindowPoint point: CGPoint,
        in window: NSWindow
    ) throws -> NSEvent {
        try XCTUnwrap(NSEvent.mouseEvent(
            with: type,
            location: point,
            modifierFlags: [],
            timestamp: 0,
            windowNumber: window.windowNumber,
            context: nil,
            eventNumber: 0,
            clickCount: 1,
            pressure: 1
        ))
    }

    private func windowPoint(
        forDocumentPoint docPoint: CGPoint,
        canvas: DiagramCanvasView
    ) -> CGPoint {
        canvas.convert(docPoint, to: nil)
    }

    func testRightDragOnEmptySpacePansBoard() throws {
        let (window, scrollView, canvas, model) = makeCanvasFixture()
        var presentedMenu = false
        canvas.presentContextMenu = { _, _, _ in presentedMenu = true }

        let start = CGPoint(x: 300, y: 250)
        let end = CGPoint(x: 360, y: 210) // +60 right, -40 down in window (AppKit bottom-left)
        let before = scrollView.contentView.bounds.origin

        canvas.rightMouseDown(with: try mouseEvent(.rightMouseDown, atWindowPoint: start, in: window))
        canvas.rightMouseDragged(with: try mouseEvent(.rightMouseDragged, atWindowPoint: end, in: window))
        canvas.rightMouseUp(with: try mouseEvent(.rightMouseUp, atWindowPoint: end, in: window))

        let after = scrollView.contentView.bounds.origin
        // Moving cursor right (+60) and down (-40 in AppKit window coords = +40 in flipped doc Y)
        // scrolls origin left (-60) and up (-40).
        XCTAssertEqual(after.x - before.x, -60, accuracy: 0.5)
        XCTAssertEqual(after.y - before.y, -40, accuracy: 0.5)
        XCTAssertEqual(model.visibleRect.origin.x, after.x, accuracy: 0.5)
        XCTAssertEqual(model.visibleRect.origin.y, after.y, accuracy: 0.5)
        XCTAssertFalse(presentedMenu)
    }

    func testRightDragOverNodeFrameAndEdgePansWithoutMutatingSelectionOrNodes() throws {
        let frame = DiagramNode(shape: NodeShape.frame.rawValue, x: 1100, y: 1100, width: 320, height: 240, text: "Frame", colorHex: "#F2F2F7")
        let nodeA = DiagramNode(shape: NodeShape.rectangle.rawValue, x: 1140, y: 1160, width: 120, height: 60, text: "A", colorHex: "#FFFFFF")
        let nodeB = DiagramNode(shape: NodeShape.rectangle.rawValue, x: 1520, y: 1160, width: 120, height: 60, text: "B", colorHex: "#FFFFFF")
        let edge = DiagramEdge(from: nodeA.id, to: nodeB.id, hasArrow: true)
        let diagram = Diagram(nodes: [frame, nodeA, nodeB], edges: [edge])

        let (window, scrollView, canvas, model) = makeCanvasFixture(diagram: diagram)
        model.selectOnly(node: nodeB.id)
        var presentedMenu = false
        canvas.presentContextMenu = { _, _, _ in presentedMenu = true }

        let targets: [CGPoint] = [
            nodeA.center,
            CGPoint(x: frame.x + 280, y: frame.y + 200),
            CGPoint(x: (nodeA.frame.maxX + nodeB.frame.minX) / 2, y: nodeA.center.y)
        ]

        for docTarget in targets {
            let startWin = windowPoint(forDocumentPoint: docTarget, canvas: canvas)
            let endWin = CGPoint(x: startWin.x + 45, y: startWin.y + 25)
            let before = scrollView.contentView.bounds.origin

            canvas.rightMouseDown(with: try mouseEvent(.rightMouseDown, atWindowPoint: startWin, in: window))
            canvas.rightMouseDragged(with: try mouseEvent(.rightMouseDragged, atWindowPoint: endWin, in: window))
            canvas.rightMouseUp(with: try mouseEvent(.rightMouseUp, atWindowPoint: endWin, in: window))

            let after = scrollView.contentView.bounds.origin
            XCTAssertEqual(after.x - before.x, -45, accuracy: 0.5)
            XCTAssertEqual(after.y - before.y, 25, accuracy: 0.5)
        }

        XCTAssertEqual(model.selectedNodes, [nodeB.id])
        XCTAssertEqual(model.diagram.node(nodeA.id)?.frame, nodeA.frame)
        XCTAssertEqual(model.diagram.node(frame.id)?.frame, frame.frame)
        XCTAssertFalse(presentedMenu)
    }

    func testRightClickThresholdAndPanUnderMagnification() throws {
        let node = DiagramNode(shape: NodeShape.rectangle.rawValue, x: 1100, y: 1100, width: 200, height: 120, text: "N", colorHex: "#FFFFFF")
        let (window, scrollView, canvas, _) = makeCanvasFixture(diagram: Diagram(nodes: [node], edges: []))
        scrollView.magnification = 0.25

        var menuCount = 0
        canvas.presentContextMenu = { _, _, _ in menuCount += 1 }

        // 2pt window movement (8pt in doc coords at 0.25 zoom) stays below threshold -> context menu.
        let startWin = windowPoint(forDocumentPoint: node.center, canvas: canvas)
        let jitterWin = CGPoint(x: startWin.x + 2, y: startWin.y)
        let originBeforeJitter = scrollView.contentView.bounds.origin

        canvas.rightMouseDown(with: try mouseEvent(.rightMouseDown, atWindowPoint: startWin, in: window))
        canvas.rightMouseDragged(with: try mouseEvent(.rightMouseDragged, atWindowPoint: jitterWin, in: window))
        canvas.rightMouseUp(with: try mouseEvent(.rightMouseUp, atWindowPoint: jitterWin, in: window))

        XCTAssertEqual(scrollView.contentView.bounds.origin.x, originBeforeJitter.x, accuracy: 0.1)
        XCTAssertEqual(scrollView.contentView.bounds.origin.y, originBeforeJitter.y, accuracy: 0.1)
        XCTAssertEqual(menuCount, 1)

        // 20pt window movement at 0.25 zoom pans by 80 document units and suppresses menu.
        let dragWin = CGPoint(x: startWin.x + 20, y: startWin.y - 10)
        canvas.rightMouseDown(with: try mouseEvent(.rightMouseDown, atWindowPoint: startWin, in: window))
        canvas.rightMouseDragged(with: try mouseEvent(.rightMouseDragged, atWindowPoint: dragWin, in: window))
        canvas.rightMouseUp(with: try mouseEvent(.rightMouseUp, atWindowPoint: dragWin, in: window))

        XCTAssertEqual(scrollView.contentView.bounds.origin.x - originBeforeJitter.x, -80, accuracy: 0.5)
        XCTAssertEqual(scrollView.contentView.bounds.origin.y - originBeforeJitter.y, -40, accuracy: 0.5)
        XCTAssertEqual(menuCount, 1)
    }

    func testRightDragAndReturnToOriginDoesNotOpenContextMenu() throws {
        let node = DiagramNode(shape: NodeShape.rectangle.rawValue, x: 1100, y: 1100, width: 160, height: 80, text: "N", colorHex: "#FFFFFF")
        let (window, _, canvas, _) = makeCanvasFixture(diagram: Diagram(nodes: [node], edges: []))

        var presentedMenu = false
        canvas.presentContextMenu = { _, _, _ in presentedMenu = true }

        let startWin = windowPoint(forDocumentPoint: node.center, canvas: canvas)
        let awayWin = CGPoint(x: startWin.x + 30, y: startWin.y)

        canvas.rightMouseDown(with: try mouseEvent(.rightMouseDown, atWindowPoint: startWin, in: window))
        canvas.rightMouseDragged(with: try mouseEvent(.rightMouseDragged, atWindowPoint: awayWin, in: window))
        canvas.rightMouseDragged(with: try mouseEvent(.rightMouseDragged, atWindowPoint: startWin, in: window))
        canvas.rightMouseUp(with: try mouseEvent(.rightMouseUp, atWindowPoint: startWin, in: window))

        XCTAssertFalse(presentedMenu)
    }

    func testShortRightClickOnNodeOpensContextMenuAndEndsEditing() throws {
        let nodeA = DiagramNode(shape: NodeShape.rectangle.rawValue, x: 1100, y: 1100, width: 140, height: 70, text: "A", colorHex: "#FFFFFF")
        let nodeB = DiagramNode(shape: NodeShape.rectangle.rawValue, x: 1320, y: 1100, width: 140, height: 70, text: "B", colorHex: "#FFFFFF")
        let (window, _, canvas, model) = makeCanvasFixture(diagram: Diagram(nodes: [nodeA, nodeB], edges: []))

        model.beginEditing(nodeA.id)
        XCTAssertEqual(model.editingNodeID, nodeA.id)

        var capturedMenu: NSMenu?
        canvas.presentContextMenu = { menu, _, _ in capturedMenu = menu }

        let clickWin = windowPoint(forDocumentPoint: nodeB.center, canvas: canvas)
        canvas.rightMouseDown(with: try mouseEvent(.rightMouseDown, atWindowPoint: clickWin, in: window))
        canvas.rightMouseUp(with: try mouseEvent(.rightMouseUp, atWindowPoint: clickWin, in: window))

        XCTAssertNil(model.editingNodeID)
        XCTAssertEqual(model.selectedNodes, [nodeB.id])
        XCTAssertNotNil(capturedMenu)
        XCTAssertTrue(capturedMenu?.items.contains { $0.title == "Text bearbeiten" } ?? false)
    }

    func testRightDragWhileEditingOrInteractingWithEmbedStillPansBoard() throws {
        var embed = DiagramNode(shape: NodeShape.rectangle.rawValue, x: 1100, y: 1100, width: 320, height: 220, text: "", colorHex: "#FFFFFF")
        embed.embedURL = "https://docs.google.com/document/d/abc/edit"
        let (window, scrollView, canvas, model) = makeCanvasFixture(diagram: Diagram(nodes: [embed], edges: []))

        model.beginInteracting(embed.id)
        let startWin = windowPoint(forDocumentPoint: embed.center, canvas: canvas)
        let endWin = CGPoint(x: startWin.x - 40, y: startWin.y + 30)
        let before = scrollView.contentView.bounds.origin

        canvas.rightMouseDown(with: try mouseEvent(.rightMouseDown, atWindowPoint: startWin, in: window))
        XCTAssertTrue(scrollView.hitTest(startWin) === canvas)
        canvas.rightMouseDragged(with: try mouseEvent(.rightMouseDragged, atWindowPoint: endWin, in: window))
        canvas.rightMouseUp(with: try mouseEvent(.rightMouseUp, atWindowPoint: endWin, in: window))

        let after = scrollView.contentView.bounds.origin
        XCTAssertEqual(after.x - before.x, 40, accuracy: 0.5)
        XCTAssertEqual(after.y - before.y, 30, accuracy: 0.5)
        XCTAssertEqual(model.interactingNodeID, embed.id)
    }

    func testRightDragOutsideDocumentBoundsPansFreely() throws {
        let (window, scrollView, canvas, _) = makeCanvasFixture(initialOrigin: NSPoint(x: -500, y: -300))
        let start = CGPoint(x: 100, y: 100)
        let end = CGPoint(x: 150, y: 80)

        XCTAssertTrue(scrollView.hitTest(start) === canvas)
        canvas.rightMouseDown(with: try mouseEvent(.rightMouseDown, atWindowPoint: start, in: window))
        canvas.rightMouseDragged(with: try mouseEvent(.rightMouseDragged, atWindowPoint: end, in: window))
        canvas.rightMouseUp(with: try mouseEvent(.rightMouseUp, atWindowPoint: end, in: window))

        XCTAssertEqual(scrollView.contentView.bounds.origin.x, -550, accuracy: 0.5)
        XCTAssertEqual(scrollView.contentView.bounds.origin.y, -320, accuracy: 0.5)
    }
}
