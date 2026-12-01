// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Jan Gehring
//
// This file is part of Pangea. See the LICENSE file for details.

import XCTest
import AppKit
@testable import Pangea

@MainActor
final class WhiteboardZoomTests: XCTestCase {
    private final class FlippedDocumentView: NSView {
        override var isFlipped: Bool { true }
    }

    private func makeScrollFixture(
        windowSize: CGSize = CGSize(width: 800, height: 600),
        documentSize: CGSize = CGSize(width: 4000, height: 4000)
    ) -> (window: NSWindow, scrollView: ZoomingScrollView, documentView: FlippedDocumentView) {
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
        let doc = FlippedDocumentView(frame: NSRect(origin: .zero, size: documentSize))
        scrollView.documentView = doc
        window.contentView = scrollView
        window.layoutIfNeeded()
        return (window, scrollView, doc)
    }

    private func wheelEvent(
        deltaY: Int32,
        atWindowPoint windowPoint: CGPoint,
        in window: NSWindow
    ) throws -> NSEvent {
        guard let screenHeight = NSScreen.screens.first?.frame.height else {
            throw XCTSkip("No screen available to convert CGEvent coordinates")
        }
        guard let cg = CGEvent(
            scrollWheelEvent2Source: nil,
            units: .line,
            wheelCount: 1,
            wheel1: deltaY,
            wheel2: 0,
            wheel3: 0
        ) else {
            XCTFail("Failed to create CGEvent")
            throw XCTSkip("CGEvent unavailable")
        }
        let screenPoint = window.convertPoint(toScreen: windowPoint)
        cg.location = CGPoint(x: screenPoint.x, y: screenHeight - screenPoint.y)
        return try XCTUnwrap(NSEvent(cgEvent: cg))
    }

    func testMouseWheelZoomPreservesCursorPointOutsideAllBoardEdges() throws {
        let (window, scrollView, _) = makeScrollFixture()
        let cursorInWindow = CGPoint(x: 220, y: 170)

        let outOfBoundsOrigins = [
            NSPoint(x: -600, y: -400),   // beyond top-left
            NSPoint(x: 3700, y: 3800),   // beyond bottom-right
            NSPoint(x: -300, y: 3750),   // beyond bottom-left
            NSPoint(x: 3650, y: -250)    // beyond top-right
        ]

        for origin in outOfBoundsOrigins {
            scrollView.magnification = 1.0
            scrollView.contentView.scroll(to: origin)
            scrollView.reflectScrolledClipView(scrollView.contentView)

            let expectedDocPoint = scrollView.contentView.convert(cursorInWindow, from: nil)

            for _ in 0..<5 {
                let event = try wheelEvent(deltaY: 1, atWindowPoint: cursorInWindow, in: window)
                scrollView.scrollWheel(with: event)
                let currentDocPoint = scrollView.contentView.convert(cursorInWindow, from: nil)
                XCTAssertEqual(currentDocPoint.x, expectedDocPoint.x, accuracy: 0.5)
                XCTAssertEqual(currentDocPoint.y, expectedDocPoint.y, accuracy: 0.5)
                XCTAssertTrue(scrollView.documentVisibleRect.contains(expectedDocPoint))
            }

            for _ in 0..<8 {
                let event = try wheelEvent(deltaY: -1, atWindowPoint: cursorInWindow, in: window)
                scrollView.scrollWheel(with: event)
                let currentDocPoint = scrollView.contentView.convert(cursorInWindow, from: nil)
                XCTAssertEqual(currentDocPoint.x, expectedDocPoint.x, accuracy: 0.5)
                XCTAssertEqual(currentDocPoint.y, expectedDocPoint.y, accuracy: 0.5)
                XCTAssertTrue(scrollView.documentVisibleRect.contains(expectedDocPoint))
            }
        }
    }

    func testZoomOutPastDocumentWidthAndBackInDoesNotJump() {
        let (window, scrollView, _) = makeScrollFixture(windowSize: CGSize(width: 1200, height: 800))
        scrollView.contentView.scroll(to: NSPoint(x: 1400, y: 1600))
        scrollView.reflectScrolledClipView(scrollView.contentView)

        let cursorInWindow = CGPoint(x: 980, y: 650)
        let targetDocPoint = scrollView.contentView.convert(cursorInWindow, from: nil)

        for _ in 0..<16 {
            let point = scrollView.contentView.convert(cursorInWindow, from: nil)
            let newMag = max(scrollView.magnification / 1.1, scrollView.minMagnification)
            scrollView.setMagnification(newMag, centeredAt: point)
            let after = scrollView.contentView.convert(cursorInWindow, from: nil)
            XCTAssertEqual(after.x, targetDocPoint.x, accuracy: 0.5)
            XCTAssertEqual(after.y, targetDocPoint.y, accuracy: 0.5)
        }
        XCTAssertEqual(scrollView.magnification, WhiteboardModel.minMagnification, accuracy: 0.001)

        for _ in 0..<10 {
            let point = scrollView.contentView.convert(cursorInWindow, from: nil)
            let newMag = min(scrollView.magnification * 1.1, scrollView.maxMagnification)
            scrollView.setMagnification(newMag, centeredAt: point)
            let after = scrollView.contentView.convert(cursorInWindow, from: nil)
            XCTAssertEqual(after.x, targetDocPoint.x, accuracy: 0.5)
            XCTAssertEqual(after.y, targetDocPoint.y, accuracy: 0.5)
        }
        _ = window
    }

    func testZoomAtLimitsLeavesVisibleRectUnchanged() throws {
        let (window, scrollView, _) = makeScrollFixture()
        scrollView.contentView.scroll(to: NSPoint(x: -500, y: -300))
        scrollView.reflectScrolledClipView(scrollView.contentView)
        scrollView.magnification = WhiteboardModel.minMagnification
        let beforeMin = scrollView.documentVisibleRect

        let zoomOut = try wheelEvent(deltaY: -1, atWindowPoint: CGPoint(x: 200, y: 200), in: window)
        scrollView.scrollWheel(with: zoomOut)
        XCTAssertEqual(scrollView.documentVisibleRect, beforeMin)

        scrollView.magnification = WhiteboardModel.maxMagnification
        let beforeMax = scrollView.documentVisibleRect
        let zoomIn = try wheelEvent(deltaY: 1, atWindowPoint: CGPoint(x: 200, y: 200), in: window)
        scrollView.scrollWheel(with: zoomIn)
        XCTAssertEqual(scrollView.documentVisibleRect, beforeMax)
    }

    func testHitTestOutsideDocumentBoundsForwardsToDocumentView() {
        let (_, scrollView, doc) = makeScrollFixture()
        scrollView.contentView.scroll(to: NSPoint(x: -500, y: -300))
        scrollView.reflectScrolledClipView(scrollView.contentView)

        let hit = scrollView.hitTest(NSPoint(x: 50, y: 50))
        XCTAssertTrue(hit === doc)
    }

    func testAddNodeInNegativeViewportShiftsIntoPositiveDocumentSpace() {
        let (_, scrollView, _) = makeScrollFixture()
        let note = Note(positionX: 0, positionY: 0, kind: .whiteboard)
        let model = WhiteboardModel(note: note)
        model.scrollView = scrollView

        scrollView.contentView.scroll(to: NSPoint(x: -600, y: -400))
        scrollView.reflectScrolledClipView(scrollView.contentView)
        model.syncFromScrollView()

        model.addNode(.rectangle, colorHex: "#FFFFFF")

        let inserted = model.diagram.nodes[0]
        XCTAssertGreaterThanOrEqual(inserted.x, 0)
        XCTAssertGreaterThanOrEqual(inserted.y, 0)
        XCTAssertTrue(scrollView.documentVisibleRect.intersects(inserted.frame))
    }
}
