// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Jan Gehring
//
// This file is part of Pangea. See the LICENSE file for details.

import Foundation
import Observation

enum MiroError: LocalizedError {
    case invalidBoard
    case api(status: Int, message: String)
    case decoding

    var errorDescription: String? {
        switch self {
        case .invalidBoard:
            return String(localized: "No valid Miro board. Check the board URL or ID in Settings.")
        case let .api(status, message):
            return String(localized: "Miro request failed (HTTP \(status)): \(message)")
        case .decoding:
            return String(localized: "Could not read the response from Miro.")
        }
    }

    /// Pulls a human-readable message out of a Miro error body, else raw text.
    static func message(from data: Data) -> String {
        if let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let message = object["message"] as? String {
            return message
        }
        return String(data: data, encoding: .utf8) ?? String(localized: "Unknown error")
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
    func exportDiagram(_ diagram: Diagram, toBoard boardRef: String) async throws {
        guard let boardID = MiroBoardID.parse(boardRef) else { throw MiroError.invalidBoard }
        let offset = MiroExport.centerOffset(of: diagram.nodes)

        var idMap: [UUID: String] = [:]
        var frameContexts: [UUID: MiroExport.ParentContext] = [:]

        // 1. Real Miro frames; remember each frame's id + document top-left.
        for node in diagram.nodes where node.isFrame {
            let miroID = try await createFrame(node, offset: offset, board: boardID)
            idMap[node.id] = miroID
            frameContexts[node.id] = MiroExport.ParentContext(id: miroID, frameTopLeft: CGPoint(x: node.x, y: node.y))
        }

        // 2. Everything else, parented to its frame (so it moves with the frame).
        for node in diagram.nodes where !node.isFrame {
            let parent = node.frameID.flatMap { frameContexts[$0] }
            if node.isEmbed {
                idMap[node.id] = try await createEmbed(node, offset: offset, parent: parent, board: boardID)
                continue
            }
            if node.isImage {
                idMap[node.id] = try await createImage(node, offset: offset, parent: parent, board: boardID)
                continue
            }
            switch MiroExport.item(for: node, offset: offset, parent: parent) {
            case .shape(let shape):
                idMap[node.id] = try await create(shape, board: boardID, endpoint: "shapes")
            case .text(let text):
                idMap[node.id] = try await create(text, board: boardID, endpoint: "texts")
            }
        }

        // 3. Connectors.
        for edge in diagram.edges {
            guard let start = idMap[edge.from], let end = idMap[edge.to] else { continue }
            _ = try await create(MiroExport.connector(edge, from: start, to: end), board: boardID, endpoint: "connectors")
        }

        // 4. Groups (best-effort): each Pangea group → a Miro group. Frames can't
        // be grouped, and Miro may reject grouping across frames, so a failure
        // here shouldn't abort the whole export.
        for gid in Set(diagram.nodes.compactMap(\.groupID)) {
            let memberIDs = diagram.nodes
                .filter { $0.groupID == gid && !$0.isFrame }
                .compactMap { idMap[$0.id] }
            guard memberIDs.count >= 2 else { continue }
            try? await createGroup(itemIDs: memberIDs, board: boardID)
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
        } catch MiroError.api(let status, _) where (400..<500).contains(status) {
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
        } catch MiroError.api(let status, _) where (400..<500).contains(status) {
            // Fallback: a plain rectangle with the title + URL.
            let title = node.embedTitle?.isEmpty == false ? node.embedTitle! : String(localized: "Google document")
            var fallback = node
            fallback.embedURL = nil
            fallback.text = "\(title)\n\(url)"
            switch MiroExport.item(for: fallback, offset: offset, parent: parent) {
            case .shape(let shape): return try await create(shape, board: board, endpoint: "shapes")
            case .text(let text): return try await create(text, board: board, endpoint: "texts")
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
        guard let http = response as? HTTPURLResponse else {
            throw MiroError.api(status: -1, message: String(localized: "No HTTP response"))
        }
        guard (200..<300).contains(http.statusCode) else {
            throw MiroError.api(status: http.statusCode, message: MiroError.message(from: data))
        }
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
        guard let http = response as? HTTPURLResponse else {
            throw MiroError.api(status: -1, message: String(localized: "No HTTP response"))
        }
        guard (200..<300).contains(http.statusCode) else {
            throw MiroError.api(status: http.statusCode, message: MiroError.message(from: data))
        }
        guard let created = try? JSONDecoder().decode(CreatedItem.self, from: data) else {
            throw MiroError.decoding
        }
        return created.id
    }

    // MARK: - Plumbing

    /// POSTs an encodable body to a board sub-resource and returns the new item id.
    private func create<Body: Encodable>(_ body: Body, board: String, endpoint: String) async throws -> String {
        var request = URLRequest(url: baseURL.appendingPathComponent("boards/\(board)/\(endpoint)"))
        request.httpMethod = "POST"
        request.setValue("Bearer \(try await token())", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.httpBody = try JSONEncoder().encode(body)

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw MiroError.api(status: -1, message: String(localized: "No HTTP response"))
        }
        guard (200..<300).contains(http.statusCode) else {
            throw MiroError.api(status: http.statusCode, message: MiroError.message(from: data))
        }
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

    init(auth: MiroAuth) { self.auth = auth }

    var isConnected: Bool { auth.isConnected }

    /// The user's boards, for the export target picker.
    func boards() async throws -> [MiroBoardSummary] {
        try await makeClient().listBoards()
    }

    /// Exports the diagram to a specific board (URL or id).
    func export(_ diagram: Diagram, to boardRef: String) async throws {
        guard MiroBoardID.parse(boardRef) != nil else { throw MiroError.invalidBoard }
        try await makeClient().exportDiagram(diagram, toBoard: boardRef)
    }

    private func makeClient() -> MiroClient {
        MiroClient(token: { [auth] in try await auth.validAccessToken() })
    }
}
