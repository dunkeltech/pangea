// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Jan Gehring
//
// This file is part of Pangea. See the LICENSE file for details.

import Foundation

/// Serializes a whiteboard `Diagram` into LLM-readable English text so the AI can
/// reason about which nodes exist, what they contain and how they connect. Pure
/// (no state) and used both as assistant context and as the note's searchable
/// `content` mirror for RAG/search.
enum DiagramText {
    static func describe(_ diagram: Diagram, title: String? = nil) -> String {
        let cleanTitle = title?.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasTitle = cleanTitle?.isEmpty == false
        let titlePrefix = hasTitle ? " “\(cleanTitle!)”" : ""

        let elements = diagram.nodes.filter { !$0.isFrame }
        let frames = diagram.orderedFrames
        guard !elements.isEmpty || !frames.isEmpty else {
            return hasTitle
                ? "Empty whiteboard “\(cleanTitle!)” (no elements)."
                : "Empty whiteboard (no elements)."
        }

        var lines: [String] = []
        lines.append("Whiteboard\(titlePrefix) with \(count(elements.count, "element", "elements")) "
                     + "and \(count(diagram.edges.count, "connection", "connections")).")

        if !frames.isEmpty {
            lines.append("")
            lines.append("Frames:")
            for frame in frames {
                let children = diagram.nodes.filter { $0.frameID == frame.id }
                let childList = children.isEmpty
                    ? "empty"
                    : children.map { child in
                        child.isFrame
                            ? "\(quoted(frameTitle(child))) (frame)"
                            : quoted(label(for: child, in: diagram))
                    }.joined(separator: ", ")
                if let parentID = frame.frameID, let parent = frames.first(where: { $0.id == parentID }) {
                    lines.append("- \(quoted(frameTitle(frame))) (in frame \(quoted(frameTitle(parent)))) contains: \(childList)")
                } else {
                    lines.append("- \(quoted(frameTitle(frame))) contains: \(childList)")
                }
            }
        }

        if !elements.isEmpty {
            lines.append("")
            lines.append("Elements:")
            for node in elements {
                var desc = "- " + elementName(node, in: diagram)
                if let frameID = node.frameID, let frame = frames.first(where: { $0.id == frameID }) {
                    desc += " — in frame \(quoted(frameTitle(frame)))"
                }
                lines.append(desc)
            }
        }

        if !diagram.edges.isEmpty {
            lines.append("")
            lines.append("Connections:")
            for edge in diagram.edges {
                guard let from = diagram.node(edge.from), let to = diagram.node(edge.to) else { continue }
                lines.append("- \(quoted(label(for: from, in: diagram))) \(arrow(edge)) \(quoted(label(for: to, in: diagram)))")
            }
        }

        let embeds = elements.filter { $0.isEmbed }
        if !embeds.isEmpty {
            lines.append("")
            lines.append("Embedded documents:")
            for embed in embeds {
                lines.append("- \(quoted(embedTitle(embed))) (\(embed.embedURL ?? ""))")
                if let text = embed.embedText?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty {
                    lines.append(text)
                }
            }
        }

        return lines.joined(separator: "\n")
    }

    // MARK: - Helpers

    private static func elementName(_ node: DiagramNode, in diagram: Diagram) -> String {
        if node.isEmbed {
            return "\(quoted(embedTitle(node))) (Google document)"
        }
        if node.isImage {
            return hasText(node) ? "\(quoted(cleanText(node.text))) (image)" : "[image]"
        }
        return "\(quoted(label(for: node, in: diagram))) (\(shapeName(node.nodeShape)))"
    }

    /// A stable label for edge references: the node's text/embed title, else
    /// "[image]" for an image, else a positional fallback ("Element 3").
    private static func label(for node: DiagramNode, in diagram: Diagram) -> String {
        if node.isFrame { return frameTitle(node) }
        if node.isEmbed { return embedTitle(node) }
        if hasText(node) { return cleanText(node.text) }
        if node.isImage { return "[image]" }
        let index = (diagram.nodes.filter { !$0.isFrame }.firstIndex(of: node) ?? 0) + 1
        return "Element \(index)"
    }

    private static func embedTitle(_ node: DiagramNode) -> String {
        let title = node.embedTitle?.trimmingCharacters(in: .whitespacesAndNewlines)
        return (title?.isEmpty == false) ? title! : "Google document"
    }

    private static func frameTitle(_ frame: DiagramNode) -> String {
        hasText(frame) ? cleanText(frame.text) : "Frame"
    }

    private static func shapeName(_ shape: NodeShape) -> String {
        switch shape {
        case .rectangle: return "rectangle"
        case .ellipse: return "ellipse"
        case .stickyNote: return "sticky note"
        case .text: return "text"
        case .frame: return "frame"
        }
    }

    /// Arrowhead placement → direction symbol.
    private static func arrow(_ edge: DiagramEdge) -> String {
        switch (edge.hasStartArrow, edge.hasArrow) {
        case (true, true): return "↔"
        case (true, false): return "←"
        case (false, true): return "→"
        case (false, false): return "—"
        }
    }

    private static func hasText(_ node: DiagramNode) -> Bool {
        !node.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private static func cleanText(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "\n", with: " ")
    }

    private static func quoted(_ string: String) -> String { "“\(string)”" }

    private static func count(_ n: Int, _ singular: String, _ plural: String) -> String {
        "\(n) \(n == 1 ? singular : plural)"
    }
}
