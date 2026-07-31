// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Jan Gehring
//
// This file is part of Pangea. See the LICENSE file for details.

import Foundation
import CoreGraphics

/// Encodable request bodies for the Miro REST API v2 (numeric style values are
/// strings, as Miro expects; colours are hex strings).
enum MiroPayload {
    /// Parents an item to a frame; when set, `position` is frame-relative.
    struct Parent: Encodable, Equatable { let id: String }

    struct Shape: Encodable {
        struct Data: Encodable { let shape: String; let content: String }
        struct Style: Encodable {
            let fillColor: String
            let fillOpacity: String
            let borderColor: String
            let borderWidth: String
            let borderStyle: String
            let color: String            // text colour
            let textAlign: String
            let textAlignVertical: String
        }
        struct Position: Encodable { let x: Double; let y: Double; let origin: String }
        struct Geometry: Encodable { let width: Double; let height: Double }
        let data: Data
        let style: Style
        let position: Position
        let geometry: Geometry
        var parent: Parent?
    }

    struct Text: Encodable {
        struct Data: Encodable { let content: String }
        struct Style: Encodable { let color: String; let fontSize: String; let textAlign: String }
        struct Position: Encodable { let x: Double; let y: Double; let origin: String }
        struct Geometry: Encodable { let width: Double }
        let data: Data
        let style: Style
        let position: Position
        let geometry: Geometry
        var parent: Parent?
    }

    struct Connector: Encodable {
        struct Item: Encodable { let id: String }
        struct Style: Encodable {
            let strokeColor: String
            let strokeStyle: String
            let strokeWidth: String
            let startStrokeCap: String
            let endStrokeCap: String
        }
        let startItem: Item
        let endItem: Item
        let shape: String
        let style: Style
    }
}

/// Pure mapping from a `Diagram` to Miro request bodies. No networking here so it
/// can be unit-tested directly.
enum MiroExport {
    /// A node maps to either a shape or a text item (different endpoints).
    enum NodeItem: Equatable {
        case shape(MiroPayload.Shape)
        case text(MiroPayload.Text)
    }

    /// Identifies a frame (Miro id + its document top-left) so children can be
    /// parented to it with frame-relative coordinates.
    struct ParentContext: Equatable {
        let id: String
        let frameTopLeft: CGPoint
    }

    /// Centre of all nodes, subtracted so the export lands near the board origin.
    static func centerOffset(of nodes: [DiagramNode]) -> CGVector {
        guard let first = nodes.first else { return .zero }
        var rect = first.frame
        for node in nodes.dropFirst() { rect = rect.union(node.frame) }
        return CGVector(dx: rect.midX, dy: rect.midY)
    }

    /// - Parameter parent: when set, the item is parented to that frame and its
    ///   position is measured from the frame's top-left corner (Miro's rule).
    static func item(for node: DiagramNode, offset: CGVector, parent: ParentContext? = nil) -> NodeItem {
        let x: Double, y: Double
        if let parent {
            x = node.center.x - parent.frameTopLeft.x
            y = node.center.y - parent.frameTopLeft.y
        } else {
            x = node.center.x - offset.dx
            y = node.center.y - offset.dy
        }
        let parentPayload = parent.map { MiroPayload.Parent(id: $0.id) }
        switch node.nodeShape {
        case .text:
            return .text(MiroPayload.Text(
                data: .init(content: escapeHTML(node.text)),
                style: .init(color: node.colorHex, fontSize: "14", textAlign: "center"),
                position: .init(x: x, y: y, origin: "center"),
                geometry: .init(width: node.width),
                parent: parentPayload
            ))
        case .rectangle, .ellipse, .frame:
            let shapeType = node.nodeShape == .ellipse ? "circle" : "rectangle"
            let textColor = NoteColor.luminance(ofHex: node.colorHex) > 0.45 ? "#1a1a1a" : "#ffffff"
            // A frame's title sits at the top-left; other shapes centre their text.
            let isFrame = node.nodeShape == .frame
            return .shape(MiroPayload.Shape(
                data: .init(shape: shapeType, content: escapeHTML(node.text)),
                style: .init(
                    fillColor: node.colorHex,
                    fillOpacity: "1.0",
                    borderColor: node.borderColorHex ?? "#1a1a1a",
                    borderWidth: numberString(node.resolvedBorderWidth),
                    borderStyle: "normal",
                    color: textColor,
                    textAlign: isFrame ? "left" : "center",
                    textAlignVertical: isFrame ? "top" : "middle"
                ),
                position: .init(x: x, y: y, origin: "center"),
                geometry: .init(width: node.width, height: node.height),
                parent: parentPayload
            ))
        }
    }

    static func connector(_ edge: DiagramEdge, from startID: String, to endID: String) -> MiroPayload.Connector {
        MiroPayload.Connector(
            startItem: .init(id: startID),
            endItem: .init(id: endID),
            shape: "straight",
            style: .init(
                strokeColor: edge.colorHex ?? "#1a1a1a",
                strokeStyle: edge.isDashed ? "dashed" : "normal",
                strokeWidth: numberString(edge.resolvedThickness),
                startStrokeCap: edge.hasStartArrow ? "arrow" : "none",
                endStrokeCap: edge.hasArrow ? "arrow" : "none"
            )
        )
    }

    static func escapeHTML(_ string: String) -> String {
        string
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\n", with: "<br>")
    }

    static func numberString(_ value: Double) -> String {
        value == value.rounded() ? String(Int(value)) : String(format: "%.1f", value)
    }
}

/// Extracts a Miro board id from a full board URL or accepts a raw id.
enum MiroBoardID {
    static func parse(_ input: String) -> String? {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let range = trimmed.range(of: "/board/") {
            let after = trimmed[range.upperBound...]
            let id = String(after.prefix { $0 != "/" && $0 != "?" })
            let decoded = id.removingPercentEncoding ?? id
            return decoded.isEmpty ? nil : decoded
        }
        return trimmed
    }
}

extension MiroPayload.Shape: Equatable {}
extension MiroPayload.Shape.Data: Equatable {}
extension MiroPayload.Shape.Style: Equatable {}
extension MiroPayload.Shape.Position: Equatable {}
extension MiroPayload.Shape.Geometry: Equatable {}
extension MiroPayload.Text: Equatable {}
extension MiroPayload.Text.Data: Equatable {}
extension MiroPayload.Text.Style: Equatable {}
extension MiroPayload.Text.Position: Equatable {}
extension MiroPayload.Text.Geometry: Equatable {}
extension MiroPayload.Connector: Equatable {}
extension MiroPayload.Connector.Item: Equatable {}
extension MiroPayload.Connector.Style: Equatable {}
