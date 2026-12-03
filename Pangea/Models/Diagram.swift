// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Jan Gehring
//
// This file is part of Pangea. See the LICENSE file for details.

import Foundation

/// Distinguishes a text note from a whiteboard (diagram) note. Stored as
/// `Note.kind` so it survives as a plain string across schema migrations.
enum NoteKind: String {
    case text
    case whiteboard
}

/// The shapes a whiteboard node can take.
enum NodeShape: String, CaseIterable, Codable, Identifiable, Sendable {
    case rectangle
    case ellipse
    case stickyNote
    case text
    case frame

    var id: String { rawValue }

    /// Shapes offered in the toolbar palette (frames have their own button).
    static let paletteCases: [NodeShape] = [.rectangle, .ellipse, .stickyNote, .text]

    var title: String {
        switch self {
        case .rectangle: return String(localized: "Rectangle")
        case .ellipse: return String(localized: "Ellipse")
        case .stickyNote: return String(localized: "Sticky Note")
        case .text: return String(localized: "Text")
        case .frame: return String(localized: "Frame")
        }
    }

    var systemImage: String {
        switch self {
        case .rectangle: return "rectangle"
        case .ellipse: return "oval"
        case .stickyNote: return "note.text"
        case .text: return "textformat"
        case .frame: return "rectangle.dashed"
        }
    }
}

/// A node on the whiteboard: a shape at a position with a text label.
/// Coordinates are in unzoomed canvas space (top-left origin).
struct DiagramNode: Codable, Equatable, Identifiable, Sendable {
    var id: UUID = UUID()
    /// Raw `NodeShape` value; kept as String so unknown future shapes decode.
    var shape: String
    var x: Double
    var y: Double
    var width: Double
    var height: Double
    var text: String
    var colorHex: String
    /// Border colour/width; optional so older diagrams still decode.
    var borderColorHex: String?
    var borderWidth: Double?
    /// PNG bytes when this node is an image tile (base64 in the diagram JSON).
    var imageData: Data?
    /// Nodes sharing a `groupID` move and select together; nil = ungrouped.
    var groupID: UUID?
    /// The frame this node lives in (moves with it); nil = not in a frame.
    var frameID: UUID?
    /// Embedded Google Doc/Sheet: the source URL, a display title, and the
    /// fetched (capped) plain text used for RAG. Non-nil `embedURL` = embed node.
    var embedURL: String?
    var embedTitle: String?
    var embedText: String?

    var nodeShape: NodeShape { NodeShape(rawValue: shape) ?? .rectangle }
    /// True when this node is a container frame with a title.
    var isFrame: Bool { nodeShape == .frame }
    /// True when this node embeds a Google Doc/Sheet.
    var isEmbed: Bool { embedURL != nil }
    var frame: CGRect { CGRect(x: x, y: y, width: width, height: height) }
    var center: CGPoint { CGPoint(x: x + width / 2, y: y + height / 2) }
    var resolvedBorderWidth: Double { borderWidth ?? (nodeShape == .stickyNote ? 0 : 1) }
    /// True when this node displays an embedded image rather than a shape/text.
    var isImage: Bool { imageData != nil }
}

/// A connector between two nodes, optionally drawn with an arrowhead at `to`.
/// `curveDX/curveDY` offset the curve's midpoint from the straight line, so an
/// edge can bend into a quadratic curve (both nil/0 = straight).
struct DiagramEdge: Codable, Equatable, Identifiable, Sendable {
    var id: UUID = UUID()
    var from: UUID
    var to: UUID
    /// Arrowhead at the `to` end.
    var hasArrow: Bool = true
    var curveDX: Double?
    var curveDY: Double?
    /// All optional so diagrams saved before these existed still decode.
    var dashed: Bool?
    var thickness: Double?
    /// Arrowhead at the `from` end.
    var arrowAtStart: Bool?
    /// Line/arrow colour; `nil` uses the default edge colour.
    var colorHex: String?

    var isCurved: Bool { (curveDX ?? 0) != 0 || (curveDY ?? 0) != 0 }
    var isDashed: Bool { dashed ?? false }
    var resolvedThickness: Double { thickness ?? 2 }
    var hasStartArrow: Bool { arrowAtStart ?? false }
}

/// A live reference to a container frame (and its child nodes / internal edges)
/// hosted in another whiteboard (`sourceWhiteboardID`).
/// `x` and `y` store this board's own placement for the referenced frame.
struct DiagramFrameReference: Codable, Equatable, Identifiable, Sendable {
    var id: UUID = UUID()
    var sourceWhiteboardID: UUID
    var sourceFrameID: UUID
    var x: Double
    var y: Double
    /// Optional local parent frame on the host board containing this reference.
    var frameID: UUID? = nil
}

/// The full whiteboard document, serialised into `Note.diagramData`.
struct Diagram: Codable, Equatable, Sendable {
    var nodes: [DiagramNode] = []
    var edges: [DiagramEdge] = []
    var frameReferences: [DiagramFrameReference] = []

    static let empty = Diagram()

    enum CodingKeys: String, CodingKey {
        case nodes
        case edges
        case frameReferences
    }

    init(
        nodes: [DiagramNode] = [],
        edges: [DiagramEdge] = [],
        frameReferences: [DiagramFrameReference] = []
    ) {
        self.nodes = nodes
        self.edges = edges
        self.frameReferences = frameReferences
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        nodes = try container.decodeIfPresent([DiagramNode].self, forKey: .nodes) ?? []
        edges = try container.decodeIfPresent([DiagramEdge].self, forKey: .edges) ?? []
        frameReferences = try container.decodeIfPresent([DiagramFrameReference].self, forKey: .frameReferences) ?? []
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(nodes, forKey: .nodes)
        try container.encode(edges, forKey: .edges)
        if !frameReferences.isEmpty {
            try container.encode(frameReferences, forKey: .frameReferences)
        }
    }

    func node(_ id: UUID) -> DiagramNode? { nodes.first { $0.id == id } }

    /// Depth of `id` in the frame hierarchy (0 for root frames or nodes without a
    /// valid frame parent). Cycle-safe via visited tracking.
    func frameDepth(of id: UUID) -> Int {
        let byID = Dictionary(nodes.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return Self.frameDepth(of: id, in: byID)
    }

    private static func frameDepth(of id: UUID, in byID: [UUID: DiagramNode]) -> Int {
        var depth = 0
        var visited: Set<UUID> = [id]
        var currentID = byID[id]?.frameID
        while let parentID = currentID,
              !visited.contains(parentID),
              let parent = byID[parentID],
              parent.isFrame {
            visited.insert(parentID)
            depth += 1
            currentID = parent.frameID
        }
        return depth
    }

    /// All frames stably sorted by `(depth, originalIndex)` ascending so outer
    /// frames always precede inner frames.
    var orderedFrames: [DiagramNode] {
        let byID = Dictionary(nodes.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return nodes.enumerated()
            .filter { $0.element.isFrame }
            .sorted { lhs, rhs in
                let dL = Self.frameDepth(of: lhs.element.id, in: byID)
                let dR = Self.frameDepth(of: rhs.element.id, in: byID)
                if dL != dR { return dL < dR }
                return lhs.offset < rhs.offset
            }
            .map(\.element)
    }

    /// Valid frame ancestors of `id`, ordered `[immediateParent, grandparent, ...]`.
    /// Cycle-safe via visited tracking.
    func frameAncestors(of id: UUID) -> [UUID] {
        let byID = Dictionary(nodes.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var ancestors: [UUID] = []
        var visited: Set<UUID> = [id]
        var currentID = byID[id]?.frameID
        while let parentID = currentID,
              !visited.contains(parentID),
              let parent = byID[parentID],
              parent.isFrame {
            visited.insert(parentID)
            ancestors.append(parentID)
            currentID = parent.frameID
        }
        return ancestors
    }

    /// All descendant node IDs (both nested frames and non-frame nodes) beneath
    /// `frameID`, excluding `frameID` itself. Cycle-safe via visited tracking.
    func frameDescendants(of frameID: UUID) -> Set<UUID> {
        var childrenByParent: [UUID: [UUID]] = [:]
        for node in nodes {
            if let parentID = node.frameID {
                childrenByParent[parentID, default: []].append(node.id)
            }
        }
        var descendants: Set<UUID> = []
        var visited: Set<UUID> = [frameID]
        var queue: [UUID] = [frameID]
        var idx = 0
        while idx < queue.count {
            let current = queue[idx]
            idx += 1
            for childID in childrenByParent[current] ?? [] where !visited.contains(childID) {
                visited.insert(childID)
                descendants.insert(childID)
                queue.append(childID)
            }
        }
        return descendants
    }

    /// Direct children (both frames and non-frame nodes) whose `frameID == frameID`.
    func directChildren(ofFrame frameID: UUID) -> [DiagramNode] {
        nodes.filter { $0.frameID == frameID }
    }

    /// The deepest (and topmost in z-order) frame whose bounds contain `point`.
    func frameContaining(point: CGPoint, excluding: Set<UUID> = []) -> UUID? {
        orderedFrames.reversed().first { candidate in
            !excluding.contains(candidate.id) && candidate.frame.contains(point)
        }?.id
    }

    /// The deepest (and topmost in z-order) frame that strictly encloses `rect`.
    /// Equal-sized frames do not nest into each other.
    func frameContaining(rect: CGRect, excluding: Set<UUID> = []) -> UUID? {
        let eps: Double = 1e-6
        return orderedFrames.reversed().first { candidate in
            guard !excluding.contains(candidate.id) else { return false }
            let bounds = candidate.frame
            let enclosed = rect.minX >= bounds.minX - eps
                && rect.maxX <= bounds.maxX + eps
                && rect.minY >= bounds.minY - eps
                && rect.maxY <= bounds.maxY + eps
            let strictlyLarger = candidate.width > rect.width + eps
                || candidate.height > rect.height + eps
            return enclosed && strictlyLarger
        }?.id
    }

    /// Walks up from `frameID` to find the nearest surviving frame ancestor not
    /// in `removedIDs`.
    func survivingFrameAncestor(of frameID: UUID?, removing removedIDs: Set<UUID>) -> UUID? {
        let byID = Dictionary(nodes.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var visited: Set<UUID> = []
        var currentID = frameID
        while let id = currentID, !visited.contains(id) {
            visited.insert(id)
            guard let node = byID[id], node.isFrame else { return nil }
            if !removedIDs.contains(id) {
                return id
            }
            currentID = node.frameID
        }
        return nil
    }
}

/// Encodes/decodes a `Diagram` to/from `Note.diagramData`. Decoding is total:
/// missing or corrupt data yields an empty diagram rather than throwing.
enum DiagramStore {
    static func decode(_ data: Data?) -> Diagram {
        guard let data, !data.isEmpty,
              let diagram = try? JSONDecoder().decode(Diagram.self, from: data) else {
            return .empty
        }
        return diagram
    }

    static func encode(_ diagram: Diagram) -> Data {
        (try? JSONEncoder().encode(diagram)) ?? Data()
    }
}
