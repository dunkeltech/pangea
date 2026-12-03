// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Jan Gehring
//
// This file is part of Pangea. See the LICENSE file for details.

import XCTest
import CoreGraphics
import os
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

    func testStickyNoteMapsToStickyNoteItemAndMapsColors() {
        let square = DiagramNode(shape: NodeShape.stickyNote.rawValue, x: 10, y: 20, width: 160, height: 160, text: "Line 1\nLine 2", colorHex: "#FDE68A")
        guard case .stickyNote(let s) = MiroExport.item(for: square, offset: .zero) else { return XCTFail() }
        XCTAssertEqual(s.data.shape, "square")
        XCTAssertEqual(s.data.content, "Line 1<br>Line 2")
        XCTAssertEqual(s.style.fillColor, "light_yellow")
        XCTAssertEqual(s.style.textAlign, "center")
        XCTAssertEqual(s.style.textAlignVertical, "middle")
        XCTAssertEqual(s.position.x, 90)
        XCTAssertEqual(s.position.y, 100)
        XCTAssertEqual(s.position.origin, "center")
        XCTAssertEqual(s.geometry.width, 160)

        let wide = DiagramNode(shape: NodeShape.stickyNote.rawValue, x: 0, y: 0, width: 240, height: 120, text: "Wide", colorHex: "#93C5FD")
        guard case .stickyNote(let w) = MiroExport.item(for: wide, offset: .zero) else { return XCTFail() }
        XCTAssertEqual(w.data.shape, "rectangle")
        XCTAssertEqual(w.style.fillColor, "light_blue")

        XCTAssertEqual(MiroExport.miroStickyColor(forHex: "#111827"), "black")
        XCTAssertEqual(MiroExport.miroStickyColor(forHex: "#FF8800"), "orange")
    }

    func testStickyNoteExportsToStickyNotesEndpoint() async throws {
        let frame = DiagramNode(shape: NodeShape.frame.rawValue, x: 100, y: 100, width: 400, height: 300, text: "Board", colorHex: "#F2F2F7")
        var sticky = DiagramNode(shape: NodeShape.stickyNote.rawValue, x: 140, y: 140, width: 160, height: 160, text: "Note", colorHex: "#86EFAC")
        sticky.frameID = frame.id
        let diagram = Diagram(nodes: [frame, sticky], edges: [])

        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MockMiroURLProtocol.self]
        let client = MiroClient(token: { "test-token" }, session: URLSession(configuration: config))

        let pathsLock = OSAllocatedUnfairLock<[String]>(initialState: [])
        MockMiroURLProtocol.setHandler { request in
            let path = request.url!.path
            pathsLock.withLock { $0.append(path) }
            if path.hasSuffix("/frames") {
                return (201, "application/json", Data("{\"id\":\"miro-frame\"}".utf8))
            }
            if path.hasSuffix("/sticky_notes") {
                return (201, "application/json", Data("{\"id\":\"miro-sticky\"}".utf8))
            }
            return (500, "application/json", Data("{\"message\":\"Unexpected \(path)\"}".utf8))
        }

        try await client.exportDiagram(diagram, toBoard: "board1")
        let paths = pathsLock.withLock { $0 }
        XCTAssertEqual(paths.count, 2)
        XCTAssertTrue(paths[0].hasSuffix("/frames"))
        XCTAssertTrue(paths[1].hasSuffix("/sticky_notes"))
    }

    func testNestedFramesExportOuterFirstAndParentItemsToDirectFrame() async throws {
        let outer = DiagramNode(shape: NodeShape.frame.rawValue, x: 100, y: 100, width: 600, height: 500, text: "Outer", colorHex: "#F2F2F7")
        var inner = DiagramNode(shape: NodeShape.frame.rawValue, x: 200, y: 150, width: 300, height: 220, text: "Inner", colorHex: "#F2F2F7")
        inner.frameID = outer.id
        var child = DiagramNode(shape: NodeShape.rectangle.rawValue, x: 220, y: 170, width: 40, height: 20, text: "Inside", colorHex: "#FFFFFF")
        child.frameID = inner.id
        // Place inner before outer in nodes array to verify depth-ordered export.
        let diagram = Diagram(nodes: [inner, child, outer], edges: [])

        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MockMiroURLProtocol.self]
        let client = MiroClient(token: { "test-token" }, session: URLSession(configuration: config))

        let recordedLock = OSAllocatedUnfairLock<[(path: String, bodyData: Data)]>(initialState: [])
        MockMiroURLProtocol.setHandler { request in
            let path = request.url!.path
            let data = Self.readBody(from: request)
            let count = recordedLock.withLock { list -> Int in
                list.append((path: path, bodyData: data))
                return list.count
            }
            if path.hasSuffix("/frames") {
                let id = count == 1 ? "miro-outer" : "miro-inner"
                return (201, "application/json", Data("{\"id\":\"\(id)\"}".utf8))
            }
            if path.hasSuffix("/shapes") {
                return (201, "application/json", Data("{\"id\":\"miro-child\"}".utf8))
            }
            return (500, "application/json", Data("{\"message\":\"Unexpected \(path)\"}".utf8))
        }

        try await client.exportDiagram(diagram, toBoard: "board1")
        let calls = recordedLock.withLock { $0 }
        XCTAssertEqual(calls.count, 3)

        let body0 = try XCTUnwrap(try JSONSerialization.jsonObject(with: calls[0].bodyData) as? [String: Any])
        XCTAssertTrue(calls[0].path.hasSuffix("/frames"))
        XCTAssertEqual((body0["data"] as? [String: Any])?["title"] as? String, "Outer")
        XCTAssertNil(body0["parent"])

        let body1 = try XCTUnwrap(try JSONSerialization.jsonObject(with: calls[1].bodyData) as? [String: Any])
        XCTAssertTrue(calls[1].path.hasSuffix("/frames"))
        XCTAssertEqual((body1["data"] as? [String: Any])?["title"] as? String, "Inner")
        XCTAssertNil(body1["parent"])

        let body2 = try XCTUnwrap(try JSONSerialization.jsonObject(with: calls[2].bodyData) as? [String: Any])
        XCTAssertTrue(calls[2].path.hasSuffix("/shapes"))
        XCTAssertEqual((body2["parent"] as? [String: Any])?["id"] as? String, "miro-inner")
        let pos = body2["position"] as? [String: Any]
        XCTAssertEqual(pos?["x"] as? Double, 40) // 240 - 200 (inner top-left)
        XCTAssertEqual(pos?["y"] as? Double, 30) // 180 - 150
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

    // MARK: - Error parsing

    func testErrorParseJSONMessage() {
        let data = Data("{\"message\":\"Rate limit exceeded\"}".utf8)
        let parsed = MiroError.parseResponse(data: data, contentType: "application/json")
        XCTAssertEqual(parsed.message, "Rate limit exceeded")
        XCTAssertNil(parsed.htmlBody)
    }

    func testErrorParseHTMLBodyStripsMarkupAndKeepsRawHTML() {
        let html = """
        <!DOCTYPE html>
        <html>
        <head>
            <title>502 Bad Gateway</title>
            <style>body { font-family: sans-serif; color: #333; }</style>
            <script>console.log("ignore me");</script>
        </head>
        <body>
            <h1>502 Bad Gateway</h1>
            <p>Cloudflare &amp; Miro could not reach the origin.</p>
        </body>
        </html>
        """
        let parsed = MiroError.parseResponse(data: Data(html.utf8), contentType: "text/html; charset=utf-8")
        XCTAssertEqual(parsed.htmlBody, html)
        XCTAssertTrue(parsed.message.contains("502 Bad Gateway"))
        XCTAssertTrue(parsed.message.contains("Cloudflare & Miro could not reach the origin."))
        XCTAssertFalse(parsed.message.contains("font-family"))
        XCTAssertFalse(parsed.message.contains("console.log"))
        XCTAssertFalse(parsed.message.contains("<h1>"))
    }

    func testErrorParsePlainText() {
        let data = Data("Service temporarily unavailable".utf8)
        let parsed = MiroError.parseResponse(data: data, contentType: "text/plain")
        XCTAssertEqual(parsed.message, "Service temporarily unavailable")
        XCTAssertNil(parsed.htmlBody)
    }

    // MARK: - Checkpoint store

    func testCheckpointStoreSaveLoadAndClear() {
        let suiteName = "tech.dunkel.pangea.tests.checkpoint.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = MiroExportCheckpointStore(defaults: { UserDefaults(suiteName: suiteName)! })
        let noteID = UUID()
        let nodeID = UUID()
        let cp = MiroExportCheckpoint(
            noteID: noteID,
            boardID: "board123",
            boardRef: "https://miro.com/app/board/board123/",
            scope: .all,
            selectedNodeIDs: [],
            progress: MiroExportProgress(offset: CGVector(dx: 10, dy: 20), nodeMap: [nodeID: "m1"]),
            totalNodes: 3,
            totalEdges: 1,
            updatedAt: Date()
        )
        store.save(cp)

        let loaded = store.checkpoint(noteID: noteID, boardID: "board123", scope: .all)
        XCTAssertEqual(loaded, cp)
        XCTAssertEqual(store.checkpoints(for: noteID, scope: .all), [cp])
        XCTAssertNil(store.checkpoint(noteID: noteID, boardID: "board123", scope: .selection))

        store.clear(noteID: noteID, boardID: "board123", scope: .all)
        XCTAssertNil(store.checkpoint(noteID: noteID, boardID: "board123", scope: .all))
    }

    func testCheckpointMatchesSelectionAndAll() {
        let n1 = DiagramNode(shape: NodeShape.rectangle.rawValue, x: 0, y: 0, width: 50, height: 50, text: "A", colorHex: "#FFFFFF")
        let n2 = DiagramNode(shape: NodeShape.rectangle.rawValue, x: 100, y: 0, width: 50, height: 50, text: "B", colorHex: "#FFFFFF")
        let diagram = Diagram(nodes: [n1, n2], edges: [])

        let selCP = MiroExportCheckpoint(
            noteID: UUID(),
            boardID: "b1",
            boardRef: "b1",
            scope: .selection,
            selectedNodeIDs: [n1.id, n2.id],
            progress: MiroExportProgress(offset: .zero, nodeMap: [n1.id: "m1"]),
            totalNodes: 2,
            totalEdges: 0,
            updatedAt: Date()
        )
        XCTAssertTrue(selCP.matches(diagram: diagram, scope: .selection))
        XCTAssertFalse(selCP.matches(diagram: diagram, scope: .all))
        XCTAssertFalse(selCP.matches(diagram: Diagram(nodes: [n1], edges: []), scope: .selection))
    }

    // MARK: - Resumable export

    func testExportResumeSkipsCompletedItemsAndPreservesFrameParenting() async throws {
        let frame = DiagramNode(shape: NodeShape.frame.rawValue, x: 200, y: 150, width: 400, height: 300, text: "Group", colorHex: "#FFFFFF")
        var child1 = DiagramNode(shape: NodeShape.rectangle.rawValue, x: 220, y: 160, width: 40, height: 20, text: "First", colorHex: "#FFFFFF")
        var child2 = DiagramNode(shape: NodeShape.rectangle.rawValue, x: 300, y: 200, width: 60, height: 40, text: "Second", colorHex: "#FFFFFF")
        child1.frameID = frame.id
        child2.frameID = frame.id
        let edge = DiagramEdge(from: child1.id, to: child2.id)
        let diagram = Diagram(nodes: [frame, child1, child2], edges: [edge])

        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MockMiroURLProtocol.self]
        let session = URLSession(configuration: config)
        let client = MiroClient(token: { "test-token" }, session: session)

        let html502 = "<html><head><title>502 Bad Gateway</title></head><body><p>Upstream error</p></body></html>"
        let firstRunCounter = OSAllocatedUnfairLock(initialState: 0)
        MockMiroURLProtocol.setHandler { request in
            let url = request.url!
            let callIndex = firstRunCounter.withLock { value -> Int in
                value += 1
                return value
            }
            if callIndex == 1 {
                return (201, "application/json", Data("{\"id\":\"miro-frame-1\"}".utf8))
            } else if callIndex == 2 {
                return (201, "application/json", Data("{\"id\":\"miro-node-1\"}".utf8))
            } else {
                XCTAssertTrue(url.path.hasSuffix("/shapes"))
                return (502, "text/html; charset=utf-8", Data(html502.utf8))
            }
        }

        let progressLock = OSAllocatedUnfairLock<MiroExportProgress?>(initialState: nil)
        do {
            try await client.exportDiagram(diagram, toBoard: "board1") { progress in
                progressLock.withLock { $0 = progress }
            }
            XCTFail("Expected 502 error on 3rd item")
        } catch let error as MiroError {
            guard case let .api(status, message, htmlBody) = error else {
                return XCTFail("Unexpected MiroError: \(error)")
            }
            XCTAssertEqual(status, 502)
            XCTAssertTrue(message.contains("502 Bad Gateway"))
            XCTAssertTrue(message.contains("Upstream error"))
            XCTAssertEqual(htmlBody, html502)
        }

        let saved = try XCTUnwrap(progressLock.withLock { $0 })
        XCTAssertEqual(saved.nodeMap[frame.id], "miro-frame-1")
        XCTAssertEqual(saved.nodeMap[child1.id], "miro-node-1")
        XCTAssertNil(saved.nodeMap[child2.id])
        XCTAssertTrue(saved.edgeIDs.isEmpty)

        // Second run: resume from saved progress.
        let recordedCalls = OSAllocatedUnfairLock<[(path: String, bodyData: Data)]>(initialState: [])
        MockMiroURLProtocol.setHandler { request in
            let path = request.url!.path
            let bodyData = Self.readBody(from: request)
            recordedCalls.withLock { $0.append((path: path, bodyData: bodyData)) }
            if path.hasSuffix("/shapes") {
                return (201, "application/json", Data("{\"id\":\"miro-node-2\"}".utf8))
            } else if path.hasSuffix("/connectors") {
                return (201, "application/json", Data("{\"id\":\"miro-conn-1\"}".utf8))
            }
            return (500, "application/json", Data("{\"message\":\"Unexpected call \(path)\"}".utf8))
        }

        let finalProgress = OSAllocatedUnfairLock<MiroExportProgress?>(initialState: nil)
        try await client.exportDiagram(diagram, toBoard: "board1", resumeFrom: saved) { progress in
            finalProgress.withLock { $0 = progress }
        }

        let calls = recordedCalls.withLock { $0 }
        XCTAssertEqual(calls.count, 2)

        let shapeJSON = try XCTUnwrap(try JSONSerialization.jsonObject(with: calls[0].bodyData) as? [String: Any])
        XCTAssertTrue(calls[0].path.hasSuffix("/shapes"))
        XCTAssertEqual((shapeJSON["parent"] as? [String: Any])?["id"] as? String, "miro-frame-1")
        // child2 center = (330, 220); frame top-left = (200, 150) → relative (130, 70)
        let pos = shapeJSON["position"] as? [String: Any]
        XCTAssertEqual(pos?["x"] as? Double, 130)
        XCTAssertEqual(pos?["y"] as? Double, 70)

        let connJSON = try XCTUnwrap(try JSONSerialization.jsonObject(with: calls[1].bodyData) as? [String: Any])
        XCTAssertTrue(calls[1].path.hasSuffix("/connectors"))
        XCTAssertEqual((connJSON["startItem"] as? [String: Any])?["id"] as? String, "miro-node-1")
        XCTAssertEqual((connJSON["endItem"] as? [String: Any])?["id"] as? String, "miro-node-2")

        let completed = try XCTUnwrap(finalProgress.withLock { $0 })
        XCTAssertEqual(completed.nodeMap.count, 3)
        XCTAssertEqual(completed.edgeIDs, [edge.id])
    }

    private static func readBody(from request: URLRequest) -> Data {
        if let body = request.httpBody { return body }
        guard let stream = request.httpBodyStream else { return Data() }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
            let count = stream.read(&buffer, maxLength: buffer.count)
            if count <= 0 { break }
            data.append(buffer, count: count)
        }
        return data
    }
}

private final class MockMiroURLProtocol: URLProtocol, @unchecked Sendable {
    typealias Handler = @Sendable (URLRequest) -> (status: Int, contentType: String, data: Data)
    private static let handlerLock = OSAllocatedUnfairLock<Handler?>(initialState: nil)

    static func setHandler(_ handler: @escaping Handler) {
        handlerLock.withLock { $0 = handler }
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let handler = Self.handlerLock.withLock({ $0 }) else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        let result = handler(request)
        let response = HTTPURLResponse(
            url: request.url!,
            statusCode: result.status,
            httpVersion: "HTTP/1.1",
            headerFields: ["Content-Type": result.contentType]
        )!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: result.data)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
