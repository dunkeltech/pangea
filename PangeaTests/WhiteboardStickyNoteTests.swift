// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Jan Gehring
//
// This file is part of Pangea. See the LICENSE file for details.

import XCTest
import AppKit
@testable import Pangea

@MainActor
final class WhiteboardStickyNoteTests: XCTestCase {
    private func makeFixture(diagram: Diagram = .empty) -> (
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
        let windowSize = CGSize(width: 800, height: 600)
        let window = NSWindow(
            contentRect: NSRect(origin: CGPoint(x: 100, y: 100), size: windowSize),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        let scrollView = ZoomingScrollView(frame: NSRect(origin: .zero, size: windowSize))
        let canvas = DiagramCanvasView(model: model)
        canvas.frame = CGRect(origin: .zero, size: model.documentSize)
        scrollView.documentView = canvas
        model.scrollView = scrollView
        model.canvasView = canvas
        window.contentView = scrollView
        window.layoutIfNeeded()
        scrollView.contentView.scroll(to: NSPoint(x: 1000, y: 1000))
        scrollView.reflectScrolledClipView(scrollView.contentView)
        model.syncFromScrollView()
        return (window, scrollView, canvas, model)
    }

    private func keyEvent(
        characters: String,
        keyCode: UInt16,
        modifiers: NSEvent.ModifierFlags = [],
        window: NSWindow
    ) throws -> NSEvent {
        try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: modifiers,
            timestamp: 0,
            windowNumber: window.windowNumber,
            context: nil,
            characters: characters,
            charactersIgnoringModifiers: characters,
            isARepeat: false,
            keyCode: keyCode
        ))
    }

    private func leftClickEvent(atDocPoint docPoint: CGPoint, canvas: DiagramCanvasView, window: NSWindow) throws -> NSEvent {
        let winPoint = canvas.convert(docPoint, to: nil)
        return try XCTUnwrap(NSEvent.mouseEvent(
            with: .leftMouseDown,
            location: winPoint,
            modifierFlags: [],
            timestamp: 0,
            windowNumber: window.windowNumber,
            context: nil,
            eventNumber: 0,
            clickCount: 1,
            pressure: 1
        ))
    }

    func testFirstNPromptsForColorThenClickPlacesAndSecondNReusesColor() throws {
        let (window, _, canvas, model) = makeFixture()

        // 1st "n" with no remembered color -> requests palette, not placement yet.
        canvas.keyDown(with: try keyEvent(characters: "n", keyCode: 45, window: window))
        XCTAssertTrue(model.pendingStickyColorSelection)
        XCTAssertFalse(model.isPlacingStickyNote)
        model.pendingStickyColorSelection = false

        // User chooses color in the palette -> enters placement mode.
        model.selectStickyColor("#93C5FD", enterPlacementMode: true)
        XCTAssertEqual(model.rememberedStickyColorHex, "#93C5FD")
        XCTAssertTrue(model.isPlacingStickyNote)

        // Clicking canvas places the sticky note centered at the clicked point.
        let click1 = CGPoint(x: 1200, y: 1200)
        canvas.mouseDown(with: try leftClickEvent(atDocPoint: click1, canvas: canvas, window: window))
        XCTAssertFalse(model.isPlacingStickyNote)
        XCTAssertEqual(model.diagram.nodes.count, 1)
        let first = try XCTUnwrap(model.diagram.nodes.first)
        XCTAssertEqual(first.nodeShape, .stickyNote)
        XCTAssertEqual(first.colorHex, "#93C5FD")
        XCTAssertEqual(first.resolvedBorderWidth, 0)
        XCTAssertEqual(first.center.x, 1200, accuracy: 0.5)
        XCTAssertEqual(first.center.y, 1200, accuracy: 0.5)
        XCTAssertEqual(model.editingNodeID, first.id)

        // Commit editing & clear selection so canvas accepts next "n".
        model.endEditing()
        model.clearSelection()

        // 2nd "n" skips color selection and enters placement mode immediately.
        canvas.keyDown(with: try keyEvent(characters: "n", keyCode: 45, window: window))
        XCTAssertFalse(model.pendingStickyColorSelection)
        XCTAssertTrue(model.isPlacingStickyNote)

        let click2 = CGPoint(x: 1450, y: 1250)
        canvas.mouseDown(with: try leftClickEvent(atDocPoint: click2, canvas: canvas, window: window))
        XCTAssertEqual(model.diagram.nodes.count, 2)
        let second = try XCTUnwrap(model.diagram.nodes.last)
        XCTAssertEqual(second.nodeShape, .stickyNote)
        XCTAssertEqual(second.colorHex, "#93C5FD")
        XCTAssertEqual(second.center.x, 1450, accuracy: 0.5)
        XCTAssertEqual(second.center.y, 1250, accuracy: 0.5)
    }

    func testNWhenNodeIsSelectedTriggersTypeToEditInsteadOfStickyPlacement() throws {
        let existing = DiagramNode(shape: NodeShape.rectangle.rawValue, x: 1100, y: 1100, width: 120, height: 60, text: "Old", colorHex: "#FFFFFF")
        let (window, _, canvas, model) = makeFixture(diagram: Diagram(nodes: [existing], edges: []))
        model.selectOnly(node: existing.id)

        canvas.keyDown(with: try keyEvent(characters: "n", keyCode: 45, window: window))
        XCTAssertFalse(model.pendingStickyColorSelection)
        XCTAssertFalse(model.isPlacingStickyNote)
        XCTAssertEqual(model.editingNodeID, existing.id)
        XCTAssertEqual(model.diagram.node(existing.id)?.text, "n")
    }

    func testToolbarCreationUpdatesPreselectedColorForSubsequentN() throws {
        let (window, _, canvas, model) = makeFixture()

        model.selectStickyColor("#F9A8D4", enterPlacementMode: false)
        XCTAssertFalse(model.isPlacingStickyNote)
        XCTAssertEqual(model.rememberedStickyColorHex, "#F9A8D4")
        XCTAssertEqual(model.diagram.nodes.count, 1)
        XCTAssertEqual(model.diagram.nodes.first?.colorHex, "#F9A8D4")

        model.endEditing()
        model.clearSelection()

        // Pressing "n" after toolbar selection uses the newly chosen color directly.
        canvas.keyDown(with: try keyEvent(characters: "n", keyCode: 45, window: window))
        XCTAssertFalse(model.pendingStickyColorSelection)
        XCTAssertTrue(model.isPlacingStickyNote)

        canvas.mouseDown(with: try leftClickEvent(atDocPoint: CGPoint(x: 1300, y: 1300), canvas: canvas, window: window))
        XCTAssertEqual(model.diagram.nodes.count, 2)
        XCTAssertEqual(model.diagram.nodes.last?.colorHex, "#F9A8D4")
    }

    func testEscapeCancelsStickyPlacementAndFrameParentingWorks() throws {
        let frame = DiagramNode(shape: NodeShape.frame.rawValue, x: 1100, y: 1100, width: 400, height: 300, text: "Frame", colorHex: "#F2F2F7")
        let (window, _, canvas, model) = makeFixture(diagram: Diagram(nodes: [frame], edges: []))

        model.selectStickyColor("#FDE68A", enterPlacementMode: true)
        XCTAssertTrue(model.isPlacingStickyNote)

        canvas.keyDown(with: try keyEvent(characters: "\u{1B}", keyCode: 53, window: window))
        XCTAssertFalse(model.isPlacingStickyNote)
        XCTAssertEqual(model.diagram.nodes.count, 1)

        // Placing inside frame assigns frameID.
        canvas.keyDown(with: try keyEvent(characters: "n", keyCode: 45, window: window))
        XCTAssertTrue(model.isPlacingStickyNote)
        canvas.mouseDown(with: try leftClickEvent(atDocPoint: CGPoint(x: 1250, y: 1250), canvas: canvas, window: window))
        XCTAssertEqual(model.diagram.nodes.count, 2)
        XCTAssertEqual(model.diagram.nodes.last?.frameID, frame.id)
    }

    func testStickyNoteFontSizeScalesWithNodeSizeAndShrinksForLongText() {
        let base: CGFloat = 14
        let defaultSize = CGSize(width: 160, height: 160)

        // Default size with short or empty text uses a large Miro-like font (~67 pt).
        let emptySize = StickyNoteTextSizing.fontSize(for: "", in: defaultSize, baseFontSize: base)
        let shortSize = StickyNoteTextSizing.fontSize(for: "Ja", in: defaultSize, baseFontSize: base)
        XCTAssertGreaterThanOrEqual(emptySize, 60)
        XCTAssertEqual(shortSize, emptySize, accuracy: 0.5)

        // Larger sticky note scales font size proportionally.
        let largeSize = CGSize(width: 320, height: 320)
        let largeShortSize = StickyNoteTextSizing.fontSize(for: "Ja", in: largeSize, baseFontSize: base)
        XCTAssertEqual(largeShortSize, shortSize * 2, accuracy: 1.0)

        // Smaller sticky note scales font size down proportionally.
        let smallSize = CGSize(width: 80, height: 80)
        let smallShortSize = StickyNoteTextSizing.fontSize(for: "Ja", in: smallSize, baseFontSize: base)
        XCTAssertEqual(smallShortSize, shortSize / 2, accuracy: 1.0)

        // Long text shrinks automatically so it fits inside the default sticky note.
        let longText = Array(repeating: "Sticky note text that wraps across many lines", count: 6).joined(separator: " ")
        let fitted = StickyNoteTextSizing.fontSize(for: longText, in: defaultSize, baseFontSize: base)
        XCTAssertLessThan(fitted, base)
        XCTAssertGreaterThanOrEqual(fitted, StickyNoteTextSizing.minFontSize)

        // Enlarging the sticky note allows that same long text to use a larger font size.
        let fittedLarge = StickyNoteTextSizing.fontSize(for: longText, in: largeSize, baseFontSize: base)
        XCTAssertGreaterThan(fittedLarge, fitted)
    }
}
