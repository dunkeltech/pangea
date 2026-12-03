// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Jan Gehring
//
// This file is part of Pangea. See the LICENSE file for details.

import Foundation
import Observation

enum MiroError: LocalizedError, Equatable {
    case invalidBoard
    case api(status: Int, message: String, htmlBody: String? = nil)
    case decoding

    var errorDescription: String? {
        switch self {
        case .invalidBoard:
            return String(localized: "No valid Miro board. Check the board URL or ID in Settings.")
        case let .api(status, message, _):
            return String(localized: "Miro request failed (HTTP \(status)): \(message)")
        case .decoding:
            return String(localized: "Could not read the response from Miro.")
        }
    }

    /// Raw HTML payload when Miro or an upstream proxy returned an HTML error page.
    var htmlBody: String? {
        if case let .api(_, _, htmlBody) = self { return htmlBody }
        return nil
    }

    /// Pulls a human-readable message out of a Miro error body, extracting plain
    /// text (and preserving raw HTML) when the response is an HTML error page.
    static func parseResponse(data: Data, contentType: String? = nil) -> (message: String, htmlBody: String?) {
        if let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if let message = object["message"] as? String, !message.isEmpty {
                return (message, nil)
            }
            if let error = (object["error_description"] as? String) ?? (object["error"] as? String), !error.isEmpty {
                return (error, nil)
            }
        }
        guard let rawText = String(data: data, encoding: .utf8) else {
            return (String(localized: "Unknown error"), nil)
        }
        if isHTMLResponse(rawText, contentType: contentType) {
            let plain = extractPlainText(fromHTML: rawText)
            let message = plain.isEmpty
                ? String(localized: "HTML error response received. Switch to the HTML view to inspect it.")
                : plain
            return (message, rawText)
        }
        let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        return (trimmed.isEmpty ? String(localized: "Unknown error") : rawText, nil)
    }

    /// Pulls a human-readable message out of a Miro error body, else raw text.
    static func message(from data: Data) -> String {
        parseResponse(data: data).message
    }

    private static func isHTMLResponse(_ text: String, contentType: String?) -> Bool {
        if let ct = contentType?.lowercased(),
           ct.contains("text/html") || ct.contains("application/xhtml") {
            return true
        }
        let prefix = text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(512).lowercased()
        return prefix.hasPrefix("<!doctype html")
            || prefix.hasPrefix("<html")
            || prefix.hasPrefix("<head")
            || prefix.hasPrefix("<body")
            || (prefix.contains("<html") && prefix.contains("<body"))
    }

    /// Strips `<head>`/`<style>`/`<script>` blocks and HTML tags into readable plain text.
    static func extractPlainText(fromHTML html: String) -> String {
        let title = firstCapture(in: html, pattern: "<title[^>]*>(.*?)</title>")
            .map { decodeHTMLEntities($0).trimmingCharacters(in: .whitespacesAndNewlines) }

        var stripped = html
        for pattern in [
            "<!--.*?-->",
            "<head\\b[^>]*>.*?</head>",
            "<style\\b[^>]*>.*?</style>",
            "<script\\b[^>]*>.*?</script>",
            "<noscript\\b[^>]*>.*?</noscript>"
        ] {
            stripped = replacingRegex(stripped, pattern: pattern, with: "")
        }

        // Convert structural tags to line breaks / spaces before removing remaining tags.
        stripped = replacingRegex(stripped, pattern: "<(?:br|hr)\\s*/?>", with: "\n")
        stripped = replacingRegex(stripped, pattern: "</(?:p|div|h[1-6]|li|tr|section|article|header|footer|blockquote)>", with: "\n")
        stripped = replacingRegex(stripped, pattern: "</(?:td|th)>", with: " ")
        stripped = replacingRegex(stripped, pattern: "<[^>]+>", with: "")
        stripped = decodeHTMLEntities(stripped)

        let lines = stripped
            .components(separatedBy: .newlines)
            .map { line in
                line.replacingOccurrences(of: "[ \\t\\r]+", with: " ", options: .regularExpression)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
            }

        var normalized: [String] = []
        var previousEmpty = true
        for line in lines {
            if line.isEmpty {
                if !previousEmpty {
                    normalized.append("")
                    previousEmpty = true
                }
            } else {
                normalized.append(line)
                previousEmpty = false
            }
        }
        while normalized.last?.isEmpty == true { normalized.removeLast() }

        var bodyText = normalized.joined(separator: "\n")
        if let title, !title.isEmpty {
            if bodyText.isEmpty {
                bodyText = title
            } else if !bodyText.localizedCaseInsensitiveContains(title) {
                bodyText = "\(title)\n\n\(bodyText)"
            }
        }
        return bodyText
    }

    private static func replacingRegex(_ string: String, pattern: String, with replacement: String) -> String {
        guard let regex = try? NSRegularExpression(
            pattern: pattern,
            options: [.caseInsensitive, .dotMatchesLineSeparators]
        ) else {
            return string
        }
        let range = NSRange(string.startIndex..<string.endIndex, in: string)
        return regex.stringByReplacingMatches(in: string, options: [], range: range, withTemplate: replacement)
    }

    private static func firstCapture(in string: String, pattern: String) -> String? {
        guard let regex = try? NSRegularExpression(
            pattern: pattern,
            options: [.caseInsensitive, .dotMatchesLineSeparators]
        ) else {
            return nil
        }
        let range = NSRange(string.startIndex..<string.endIndex, in: string)
        guard let match = regex.firstMatch(in: string, options: [], range: range),
              match.numberOfRanges > 1,
              let captureRange = Range(match.range(at: 1), in: string) else {
            return nil
        }
        return String(string[captureRange])
    }

    private static func decodeHTMLEntities(_ string: String) -> String {
        var result = string
        let named: [(String, String)] = [
            ("&nbsp;", " "),
            ("&amp;", "&"),
            ("&lt;", "<"),
            ("&gt;", ">"),
            ("&quot;", "\""),
            ("&#39;", "'"),
            ("&apos;", "'")
        ]
        for (entity, replacement) in named {
            result = result.replacingOccurrences(of: entity, with: replacement)
        }
        guard let numericRegex = try? NSRegularExpression(pattern: "&#(x[0-9a-fA-F]+|[0-9]+);") else {
            return result
        }
        let matches = numericRegex.matches(in: result, range: NSRange(result.startIndex..<result.endIndex, in: result))
        for match in matches.reversed() {
            guard let fullRange = Range(match.range, in: result),
                  let codeRange = Range(match.range(at: 1), in: result) else { continue }
            let token = result[codeRange]
            let scalarValue: UInt32? = token.hasPrefix("x") || token.hasPrefix("X")
                ? UInt32(token.dropFirst(), radix: 16)
                : UInt32(token, radix: 10)
            if let scalarValue, let scalar = UnicodeScalar(scalarValue) {
                result.replaceSubrange(fullRange, with: String(scalar))
            }
        }
        return result
    }
}

/// A board the user can export to (from `GET /v2/boards`).
struct MiroBoardSummary: Identifiable, Equatable, Sendable {
    let id: String
    let name: String
    let viewLink: String?
}

/// Recreates a `Diagram` as editable objects via the Miro REST API v2. Stateless
/// and `Sendable`; the access token is fetched lazily per request.
struct MiroClient {
    private let token: @Sendable () async throws -> String
    private let session: URLSession
    private let baseURL = URL(string: "https://api.miro.com/v2")!

    init(token: @escaping @Sendable () async throws -> String, session: URLSession = .shared) {
        self.token = token
        self.session = session
    }

    /// Order: frames first (so children can be parented to them), then the other
    /// nodes, then connectors, then groups. Sequential to respect rate limits.
    /// When `resumeFrom` is provided, already-exported items are skipped and the
    /// original center offset is preserved.
    func exportDiagram(
        _ diagram: Diagram,
        toBoard boardRef: String,
        resumeFrom initial: MiroExportProgress? = nil,
        onProgress: (@Sendable (MiroExportProgress) async -> Void)? = nil
    ) async throws {
        guard let boardID = MiroBoardID.parse(boardRef) else { throw MiroError.invalidBoard }
        let offset = initial?.offset ?? MiroExport.centerOffset(of: diagram.nodes)

        var progress = initial ?? MiroExportProgress(offset: offset)
        var frameContexts: [UUID: MiroExport.ParentContext] = [:]
        for node in diagram.nodes where node.isFrame {
            if let miroID = progress.nodeMap[node.id] {
                frameContexts[node.id] = MiroExport.ParentContext(id: miroID, frameTopLeft: CGPoint(x: node.x, y: node.y))
            }
        }

        // 1. Real Miro frames (outermost before inner); remember each frame's id + document top-left.
        for node in diagram.orderedFrames {
            if progress.nodeMap[node.id] != nil { continue }
            let miroID = try await createFrame(node, offset: offset, board: boardID)
            progress.nodeMap[node.id] = miroID
            frameContexts[node.id] = MiroExport.ParentContext(id: miroID, frameTopLeft: CGPoint(x: node.x, y: node.y))
            await onProgress?(progress)
        }

        // 2. Everything else, parented to its frame (so it moves with the frame).
        for node in diagram.nodes where !node.isFrame {
            if progress.nodeMap[node.id] != nil { continue }
            let parent = node.frameID.flatMap { frameContexts[$0] }
            if node.isEmbed {
                progress.nodeMap[node.id] = try await createEmbed(node, offset: offset, parent: parent, board: boardID)
            } else if node.isImage {
                progress.nodeMap[node.id] = try await createImage(node, offset: offset, parent: parent, board: boardID)
            } else {
                switch MiroExport.item(for: node, offset: offset, parent: parent) {
                case .shape(let shape):
                    progress.nodeMap[node.id] = try await create(shape, board: boardID, endpoint: "shapes")
                case .text(let text):
                    progress.nodeMap[node.id] = try await create(text, board: boardID, endpoint: "texts")
                case .stickyNote(let stickyNote):
                    progress.nodeMap[node.id] = try await create(stickyNote, board: boardID, endpoint: "sticky_notes")
                }
            }
            await onProgress?(progress)
        }

        // 3. Connectors.
        for edge in diagram.edges {
            if progress.edgeIDs.contains(edge.id) { continue }
            guard let start = progress.nodeMap[edge.from], let end = progress.nodeMap[edge.to] else { continue }
            _ = try await create(MiroExport.connector(edge, from: start, to: end), board: boardID, endpoint: "connectors")
            progress.edgeIDs.insert(edge.id)
            await onProgress?(progress)
        }

        // 4. Groups (best-effort): each Pangea group → a Miro group. Frames can't
        // be grouped, and Miro may reject grouping across frames, so a failure
        // here shouldn't abort the whole export.
        for gid in Set(diagram.nodes.compactMap(\.groupID)) {
            if progress.groupIDs.contains(gid) { continue }
            let memberIDs = diagram.nodes
                .filter { $0.groupID == gid && !$0.isFrame }
                .compactMap { progress.nodeMap[$0.id] }
            guard memberIDs.count >= 2 else { continue }
            if (try? await createGroup(itemIDs: memberIDs, board: boardID)) != nil {
                progress.groupIDs.insert(gid)
                await onProgress?(progress)
            }
        }
    }

    /// Creates a real Miro frame. Frame fill colours are restricted, so a 4xx on
    /// the styled request is retried once without the custom fill.
    private func createFrame(_ node: DiagramNode, offset: CGVector, board: String) async throws -> String {
        struct FrameBody: Encodable {
            struct Data: Encodable { let type = "freeform"; let format = "custom"; let title: String }
            struct Style: Encodable { let fillColor: String }
            struct Position: Encodable { let x: Double; let y: Double; let origin: String }
            struct Geometry: Encodable { let width: Double; let height: Double }
            let data: Data
            var style: Style?
            let position: Position
            let geometry: Geometry
        }
        var body = FrameBody(
            data: .init(title: node.text.isEmpty ? "Frame" : node.text),
            style: .init(fillColor: node.colorHex),
            position: .init(x: node.center.x - offset.dx, y: node.center.y - offset.dy, origin: "center"),
            geometry: .init(width: node.width, height: node.height)
        )
        do {
            return try await create(body, board: board, endpoint: "frames")
        } catch MiroError.api(let status, _, _) where (400..<500).contains(status) {
            body.style = nil
            return try await create(body, board: board, endpoint: "frames")
        }
    }

    /// Creates a live embed from the node's URL. On a 4xx (e.g. Miro can't fetch
    /// a private doc) falls back to a rectangle carrying the title + URL.
    private func createEmbed(_ node: DiagramNode, offset: CGVector, parent: MiroExport.ParentContext?, board: String) async throws -> String {
        guard let url = node.embedURL else { throw MiroError.decoding }
        let x = parent.map { node.center.x - $0.frameTopLeft.x } ?? (node.center.x - offset.dx)
        let y = parent.map { node.center.y - $0.frameTopLeft.y } ?? (node.center.y - offset.dy)
        struct EmbedBody: Encodable {
            struct Data: Encodable { let url: String; let mode: String }
            struct Position: Encodable { let x: Double; let y: Double; let origin: String }
            struct Geometry: Encodable { let width: Double }
            struct Parent: Encodable { let id: String }
            let data: Data
            let position: Position
            let geometry: Geometry
            var parent: Parent?
        }
        let body = EmbedBody(
            data: .init(url: url, mode: "inline"),
            position: .init(x: x, y: y, origin: "center"),
            geometry: .init(width: node.width),
            parent: parent.map { .init(id: $0.id) }
        )
        do {
            return try await create(body, board: board, endpoint: "embeds")
        } catch MiroError.api(let status, _, _) where (400..<500).contains(status) {
            // Fallback: a plain rectangle with the title + URL.
            let title = node.embedTitle?.isEmpty == false ? node.embedTitle! : String(localized: "Google document")
            var fallback = node
            fallback.embedURL = nil
            fallback.text = "\(title)\n\(url)"
            switch MiroExport.item(for: fallback, offset: offset, parent: parent) {
            case .shape(let shape): return try await create(shape, board: board, endpoint: "shapes")
            case .text(let text): return try await create(text, board: board, endpoint: "texts")
            case .stickyNote(let stickyNote): return try await create(stickyNote, board: board, endpoint: "sticky_notes")
            }
        }
    }

    /// Groups already-created items (needs ≥2 ids).
    private func createGroup(itemIDs: [String], board: String) async throws {
        struct GroupBody: Encodable { struct Data: Encodable { let items: [String] }; let data: Data }
        _ = try await create(GroupBody(data: .init(items: itemIDs)), board: board, endpoint: "groups")
    }

    /// The user's boards (most recently modified first), for the export picker.
    func listBoards() async throws -> [MiroBoardSummary] {
        var components = URLComponents(url: baseURL.appendingPathComponent("boards"), resolvingAgainstBaseURL: false)!
        components.queryItems = [
            URLQueryItem(name: "limit", value: "50"),
            URLQueryItem(name: "sort", value: "last_modified")
        ]
        var request = URLRequest(url: components.url!)
        request.httpMethod = "GET"
        request.setValue("Bearer \(try await token())", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        let (data, response) = try await session.data(for: request)
        try validateResponse(data: data, response: response)
        struct ListResponse: Decodable {
            struct Item: Decodable { let id: String; let name: String?; let viewLink: String? }
            let data: [Item]
        }
        guard let decoded = try? JSONDecoder().decode(ListResponse.self, from: data) else {
            throw MiroError.decoding
        }
        return decoded.data.map {
            MiroBoardSummary(id: $0.id, name: ($0.name?.isEmpty == false ? $0.name! : String(localized: "(Untitled)")), viewLink: $0.viewLink)
        }
    }

    /// Uploads an image node's bytes to the board via multipart/form-data
    /// (`data` JSON part + `resource` file part) and returns the new item id.
    /// When `parent` is set the image is placed inside that frame (frame-relative
    /// position).
    private func createImage(_ node: DiagramNode, offset: CGVector, parent: MiroExport.ParentContext?, board: String) async throws -> String {
        guard let imageData = node.imageData else { throw MiroError.decoding }
        let xValue = parent.map { node.center.x - $0.frameTopLeft.x } ?? (node.center.x - offset.dx)
        let yValue = parent.map { node.center.y - $0.frameTopLeft.y } ?? (node.center.y - offset.dy)
        let x = MiroExport.numberString(xValue)
        let y = MiroExport.numberString(yValue)
        // Only the width is sent; Miro keeps the image's own aspect ratio.
        var json = "{\"position\":{\"x\":\(x),\"y\":\(y),\"origin\":\"center\"},\"geometry\":{\"width\":\(MiroExport.numberString(node.width))}"
        if let parent { json += ",\"parent\":{\"id\":\"\(parent.id)\"}" }
        json += "}"

        let boundary = "PangeaBoundary-\(UUID().uuidString)"
        var body = Data()
        func appendString(_ string: String) { body.append(Data(string.utf8)) }
        appendString("--\(boundary)\r\n")
        appendString("Content-Disposition: form-data; name=\"data\"\r\n")
        appendString("Content-Type: application/json\r\n\r\n")
        appendString(json)
        appendString("\r\n--\(boundary)\r\n")
        appendString("Content-Disposition: form-data; name=\"resource\"; filename=\"image.png\"\r\n")
        appendString("Content-Type: image/png\r\n\r\n")
        body.append(imageData)
        appendString("\r\n--\(boundary)--\r\n")

        var request = URLRequest(url: baseURL.appendingPathComponent("boards/\(board)/images"))
        request.httpMethod = "POST"
        request.setValue("Bearer \(try await token())", forHTTPHeaderField: "Authorization")
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.httpBody = body

        let (data, response) = try await session.data(for: request)
        try validateResponse(data: data, response: response)
        guard let created = try? JSONDecoder().decode(CreatedItem.self, from: data) else {
            throw MiroError.decoding
        }
        return created.id
    }

    // MARK: - Plumbing

    private func validateResponse(data: Data, response: URLResponse) throws {
        guard let http = response as? HTTPURLResponse else {
            throw MiroError.api(status: -1, message: String(localized: "No HTTP response"))
        }
        guard (200..<300).contains(http.statusCode) else {
            let contentType = http.value(forHTTPHeaderField: "Content-Type")
            let parsed = MiroError.parseResponse(data: data, contentType: contentType)
            throw MiroError.api(status: http.statusCode, message: parsed.message, htmlBody: parsed.htmlBody)
        }
    }

    /// POSTs an encodable body to a board sub-resource and returns the new item id.
    private func create<Body: Encodable>(_ body: Body, board: String, endpoint: String) async throws -> String {
        var request = URLRequest(url: baseURL.appendingPathComponent("boards/\(board)/\(endpoint)"))
        request.httpMethod = "POST"
        request.setValue("Bearer \(try await token())", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.httpBody = try JSONEncoder().encode(body)

        let (data, response) = try await session.data(for: request)
        try validateResponse(data: data, response: response)
        guard let created = try? JSONDecoder().decode(CreatedItem.self, from: data) else {
            throw MiroError.decoding
        }
        return created.id
    }

    private struct CreatedItem: Decodable { let id: String }
}

/// Bridges the UI to `MiroClient`, building the token provider from the shared
/// `MiroAuth`. `@MainActor @Observable` so it can be injected into the SwiftUI
/// environment like the other settings objects.
@MainActor
@Observable
final class MiroExportService {
    private let auth: MiroAuth
    let checkpointStore: MiroExportCheckpointStore

    init(auth: MiroAuth, checkpointStore: MiroExportCheckpointStore = MiroExportCheckpointStore()) {
        self.auth = auth
        self.checkpointStore = checkpointStore
    }

    var isConnected: Bool { auth.isConnected }

    /// The user's boards, for the export target picker.
    func boards() async throws -> [MiroBoardSummary] {
        try await makeClient().listBoards()
    }

    func checkpoints(for noteID: UUID, scope: MiroExportScope) -> [MiroExportCheckpoint] {
        checkpointStore.checkpoints(for: noteID, scope: scope)
    }

    func checkpoint(noteID: UUID, boardRef: String, scope: MiroExportScope) -> MiroExportCheckpoint? {
        guard let boardID = MiroBoardID.parse(boardRef) else { return nil }
        return checkpointStore.checkpoint(noteID: noteID, boardID: boardID, scope: scope)
    }

    func clearCheckpoint(noteID: UUID, boardRef: String, scope: MiroExportScope) {
        guard let boardID = MiroBoardID.parse(boardRef) else { return }
        checkpointStore.clear(noteID: noteID, boardID: boardID, scope: scope)
    }

    /// Exports the diagram to a specific board (URL or id).
    func export(_ diagram: Diagram, to boardRef: String) async throws {
        guard MiroBoardID.parse(boardRef) != nil else { throw MiroError.invalidBoard }
        try await makeClient().exportDiagram(diagram, toBoard: boardRef)
    }

    /// Exports the diagram with incremental checkpoint persistence so interrupted
    /// runs can resume from the last created item.
    func export(
        _ diagram: Diagram,
        noteID: UUID,
        scope: MiroExportScope,
        to boardRef: String,
        resumeFrom checkpoint: MiroExportCheckpoint? = nil
    ) async throws {
        guard let boardID = MiroBoardID.parse(boardRef) else { throw MiroError.invalidBoard }
        if checkpoint == nil {
            checkpointStore.clear(noteID: noteID, boardID: boardID, scope: scope)
        }
        let selectedNodeIDs = scope == .selection ? diagram.nodes.map(\.id) : []
        let totalNodes = diagram.nodes.count
        let totalEdges = diagram.edges.count
        let store = checkpointStore

        try await makeClient().exportDiagram(
            diagram,
            toBoard: boardRef,
            resumeFrom: checkpoint?.progress
        ) { progress in
            let updated = MiroExportCheckpoint(
                noteID: noteID,
                boardID: boardID,
                boardRef: boardRef,
                scope: scope,
                selectedNodeIDs: selectedNodeIDs,
                progress: progress,
                totalNodes: totalNodes,
                totalEdges: totalEdges,
                updatedAt: Date()
            )
            store.save(updated)
        }
        checkpointStore.clear(noteID: noteID, boardID: boardID, scope: scope)
    }

    private func makeClient() -> MiroClient {
        MiroClient(token: { [auth] in try await auth.validAccessToken() })
    }
}
