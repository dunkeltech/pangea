// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Jan Gehring
//
// This file is part of Pangea. See the LICENSE file for details.

import XCTest
@testable import Pangea

final class DiagramTextTests: XCTestCase {
    private func node(_ shape: NodeShape, _ text: String, id: UUID = UUID()) -> DiagramNode {
        DiagramNode(id: id, shape: shape.rawValue, x: 0, y: 0, width: 100, height: 60, text: text, colorHex: "#FFFFFF")
    }

    func testEmptyDiagram() {
        XCTAssertEqual(DiagramText.describe(.empty), "Empty whiteboard (no elements).")
    }

    func testNodesAndEdgesWithArrowDirections() {
        let a = node(.rectangle, "Login")
        let b = node(.ellipse, "Database")
        let end = DiagramEdge(from: a.id, to: b.id, hasArrow: true)                       // →
        let both = DiagramEdge(from: a.id, to: b.id, hasArrow: true, arrowAtStart: true)  // ↔
        let text = DiagramText.describe(Diagram(nodes: [a, b], edges: [end, both]))

        XCTAssertTrue(text.contains("2 elements"))
        XCTAssertTrue(text.contains("2 connections"))
        XCTAssertTrue(text.contains("Login"))
        XCTAssertTrue(text.contains("rectangle"))
        XCTAssertTrue(text.contains("Database"))
        XCTAssertTrue(text.contains("ellipse"))
        XCTAssertTrue(text.contains("Login” → “Database"))
        XCTAssertTrue(text.contains("Login” ↔ “Database"))
    }

    func testFrameWithChildrenAndImage() {
        let frame = node(.frame, "Auth")
        var child = node(.rectangle, "Check token")
        child.frameID = frame.id
        var image = node(.rectangle, "")
        image.imageData = Data([0x89, 0x50])
        let text = DiagramText.describe(Diagram(nodes: [frame, child, image], edges: []))

        XCTAssertTrue(text.contains("Frames:"))
        XCTAssertTrue(text.contains("Auth” contains: “Check token"))
        XCTAssertTrue(text.contains("in frame “Auth"))
        XCTAssertTrue(text.contains("[image]"))
    }

    func testEmbedNodeIncludesTitleAndText() {
        var embed = node(.rectangle, "")
        embed.embedURL = "https://docs.google.com/document/d/ABC/edit"
        embed.embedTitle = "Project plan"
        embed.embedText = "Milestone 1: Kickoff"
        let text = DiagramText.describe(Diagram(nodes: [embed], edges: []))
        XCTAssertTrue(text.contains("Embedded documents:"))
        XCTAssertTrue(text.contains("Project plan"))
        XCTAssertTrue(text.contains("Milestone 1: Kickoff"))
        XCTAssertTrue(text.contains("Google document"))
    }

    func testUnlabeledNodeGetsPositionalName() {
        let a = node(.rectangle, "")
        let b = node(.rectangle, "Target")
        let edge = DiagramEdge(from: a.id, to: b.id, hasArrow: true)
        let text = DiagramText.describe(Diagram(nodes: [a, b], edges: [edge]))
        XCTAssertTrue(text.contains("Element 1"))
    }

    func testDescribeIncludesWhiteboardTitle() {
        XCTAssertEqual(
            DiagramText.describe(.empty, title: "Roadmap"),
            "Empty whiteboard “Roadmap” (no elements)."
        )
        let a = node(.rectangle, "API")
        let text = DiagramText.describe(Diagram(nodes: [a], edges: []), title: "Backend")
        XCTAssertTrue(text.hasPrefix("Whiteboard “Backend” with 1 element"))
    }

    func testStickyNoteDescribedAsStickyNote() {
        let sticky = node(.stickyNote, "Action item")
        let text = DiagramText.describe(Diagram(nodes: [sticky], edges: []))
        XCTAssertTrue(text.contains("“Action item” (sticky note)"))
    }

    func testNestedFramesAndFrameEdges() {
        let outer = node(.frame, "System")
        var inner = node(.frame, "Auth")
        inner.frameID = outer.id
        var leaf = node(.rectangle, "JWT")
        leaf.frameID = inner.id
        let peer = node(.rectangle, "Client")
        let edge = DiagramEdge(from: peer.id, to: inner.id, hasArrow: true)

        // Put inner before outer in nodes array to verify depth-ordered output.
        let text = DiagramText.describe(Diagram(nodes: [inner, leaf, outer, peer], edges: [edge]))
        XCTAssertTrue(text.contains("“System” contains: “Auth” (frame)"))
        XCTAssertTrue(text.contains("“Auth” (in frame “System”) contains: “JWT”"))
        XCTAssertTrue(text.contains("“JWT” (rectangle) — in frame “Auth”"))
        XCTAssertTrue(text.contains("“Client” → “Auth”"))
    }
}
