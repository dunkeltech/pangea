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
enum NodeShape: String, CaseIterable, Codable, Identifiable {
    case rectangle
    case ellipse
    case text
    case frame

    var id: String { rawValue }

    /// Shapes offered in the toolbar palette (frames have their own button).
    static let paletteCases: [NodeShape] = [.rectangle, .ellipse, .text]

    var title: String {
        switch self {
        case .rectangle: return String(localized: "Rectangle")
        case .ellipse: return String(localized: "Ellipse")
        case .text: return String(localized: "Text")
        case .frame: return String(localized: "Frame")
        }
    }

    var systemImage: String {
        switch self {
        case .rectangle: return "rectangle"
        case .ellipse: return "oval"
        case .text: return "textformat"
        case .frame: return "rectangle.dashed"
        }
    }
}

/// A node on the whiteboard: a shape at a position with a text label.
/// Coordinates are in unzoomed canvas space (top-left origin).
struct DiagramNode: Codable, Equatable, Identifiable {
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
    var resolvedBorderWidth: Double { borderWidth ?? 1 }
    /// True when this node displays an embedded image rather than a shape/text.
    var isImage: Bool { imageData != nil }
}

/// A connector between two nodes, optionally drawn with an arrowhead at `to`.
/// `curveDX/curveDY` offset the curve's midpoint from the straight line, so an
/// edge can bend into a quadratic curve (both nil/0 = straight).
struct DiagramEdge: Codable, Equatable, Identifiable {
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

/// The full whiteboard document, serialised into `Note.diagramData`.
struct Diagram: Codable, Equatable {
    var nodes: [DiagramNode] = []
    var edges: [DiagramEdge] = []

    static let empty = Diagram()

    func node(_ id: UUID) -> DiagramNode? { nodes.first { $0.id == id } }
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
