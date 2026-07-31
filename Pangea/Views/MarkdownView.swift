// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Jan Gehring
//
// This file is part of Pangea. See the LICENSE file for details.

import SwiftUI

/// A block of parsed Markdown.
enum MarkdownBlock: Equatable {
    case heading(level: Int, text: String)
    case paragraph(String)
    case bulletList([String])
    case orderedList([String])
    case table(header: [String], rows: [[String]])
    case codeBlock(String)
    case horizontalRule
    case blockquote([String])
}

/// A small, dependency-free GitHub-flavoured Markdown parser covering the
/// subset the assistant produces: headings, tables, lists, code fences,
/// horizontal rules, blockquotes and inline formatting.
enum MarkdownParser {
    static func blocks(from markdown: String) -> [MarkdownBlock] {
        let lines = markdown.components(separatedBy: "\n")
        var blocks: [MarkdownBlock] = []
        var i = 0

        while i < lines.count {
            let trimmed = lines[i].trimmingCharacters(in: .whitespaces)

            if trimmed.isEmpty { i += 1; continue }

            if trimmed.hasPrefix("```") {
                var code: [String] = []
                i += 1
                while i < lines.count, !lines[i].trimmingCharacters(in: .whitespaces).hasPrefix("```") {
                    code.append(lines[i]); i += 1
                }
                if i < lines.count { i += 1 }
                blocks.append(.codeBlock(code.joined(separator: "\n")))
                continue
            }

            if isHorizontalRule(trimmed) { blocks.append(.horizontalRule); i += 1; continue }

            if let heading = heading(trimmed) { blocks.append(heading); i += 1; continue }

            if trimmed.contains("|"), i + 1 < lines.count, isTableDelimiter(lines[i + 1]) {
                let header = splitRow(trimmed)
                var rows: [[String]] = []
                i += 2
                while i < lines.count {
                    let rowText = lines[i].trimmingCharacters(in: .whitespaces)
                    guard !rowText.isEmpty, rowText.contains("|") else { break }
                    rows.append(normalize(splitRow(rowText), to: header.count))
                    i += 1
                }
                blocks.append(.table(header: header, rows: rows))
                continue
            }

            if trimmed.hasPrefix(">") {
                var quote: [String] = []
                while i < lines.count, lines[i].trimmingCharacters(in: .whitespaces).hasPrefix(">") {
                    var line = lines[i].trimmingCharacters(in: .whitespaces)
                    line.removeFirst()
                    quote.append(line.trimmingCharacters(in: .whitespaces))
                    i += 1
                }
                blocks.append(.blockquote(quote))
                continue
            }

            if isBullet(trimmed) {
                var items: [String] = []
                while i < lines.count, isBullet(lines[i].trimmingCharacters(in: .whitespaces)) {
                    items.append(bulletText(lines[i].trimmingCharacters(in: .whitespaces))); i += 1
                }
                blocks.append(.bulletList(items)); continue
            }

            if isOrdered(trimmed) {
                var items: [String] = []
                while i < lines.count, let text = orderedText(lines[i].trimmingCharacters(in: .whitespaces)) {
                    items.append(text); i += 1
                }
                blocks.append(.orderedList(items)); continue
            }

            var paragraph: [String] = []
            while i < lines.count {
                let line = lines[i].trimmingCharacters(in: .whitespaces)
                if line.isEmpty || isHorizontalRule(line) || heading(line) != nil
                    || isBullet(line) || isOrdered(line) || line.hasPrefix("```") || line.hasPrefix(">") {
                    break
                }
                if line.contains("|"), i + 1 < lines.count, isTableDelimiter(lines[i + 1]) { break }
                paragraph.append(line); i += 1
            }
            if !paragraph.isEmpty { blocks.append(.paragraph(paragraph.joined(separator: "\n"))) }
        }
        return blocks
    }

    // MARK: - Helpers

    static func heading(_ line: String) -> MarkdownBlock? {
        var level = 0
        var index = line.startIndex
        while index < line.endIndex, line[index] == "#" { level += 1; index = line.index(after: index) }
        guard (1...6).contains(level), index < line.endIndex, line[index] == " " else { return nil }
        return .heading(level: level, text: String(line[line.index(after: index)...]).trimmingCharacters(in: .whitespaces))
    }

    static func isHorizontalRule(_ line: String) -> Bool {
        let t = line.trimmingCharacters(in: .whitespaces)
        guard t.count >= 3 else { return false }
        return t.allSatisfy { $0 == "-" } || t.allSatisfy { $0 == "*" } || t.allSatisfy { $0 == "_" }
    }

    // Accept ASCII, en- and em-dashes (macOS "smart dashes" can turn --- into —).
    private static let dashCharacters: Set<Character> = ["-", "–", "—"]

    static func isTableDelimiter(_ line: String) -> Bool {
        let t = line.trimmingCharacters(in: .whitespaces)
        guard t.contains("|"), t.contains(where: { dashCharacters.contains($0) }) else { return false }
        let cells = splitRow(t)
        return !cells.isEmpty && cells.allSatisfy { cell in
            let c = cell.trimmingCharacters(in: .whitespaces)
            return !c.isEmpty && c.allSatisfy { dashCharacters.contains($0) || $0 == ":" }
        }
    }

    static func splitRow(_ line: String) -> [String] {
        var s = line.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("|") { s.removeFirst() }
        if s.hasSuffix("|") { s.removeLast() }
        return s.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
    }

    private static func normalize(_ cells: [String], to count: Int) -> [String] {
        if cells.count == count { return cells }
        if cells.count > count { return Array(cells.prefix(count)) }
        return cells + Array(repeating: "", count: count - cells.count)
    }

    private static func isBullet(_ line: String) -> Bool {
        ["- ", "* ", "+ ", "• "].contains { line.hasPrefix($0) }
    }

    private static func bulletText(_ line: String) -> String {
        String(line.dropFirst(2)).trimmingCharacters(in: .whitespaces)
    }

    private static func isOrdered(_ line: String) -> Bool {
        orderedText(line) != nil ? true : false
    }

    private static func orderedText(_ line: String) -> String? {
        var digits = ""
        var index = line.startIndex
        while index < line.endIndex, line[index].isNumber { digits.append(line[index]); index = line.index(after: index) }
        guard !digits.isEmpty, index < line.endIndex, line[index] == "." else { return nil }
        let afterDot = line.index(after: index)
        guard afterDot < line.endIndex, line[afterDot] == " " else { return nil }
        return String(line[line.index(after: afterDot)...]).trimmingCharacters(in: .whitespaces)
    }
}

/// Renders parsed Markdown as SwiftUI. Inline formatting (bold, italic, code,
/// links) uses `AttributedString`; tables use `Grid`.
struct MarkdownView: View {
    let markdown: String
    /// Wrap width for text blocks (nil = fill available width). Tables are left
    /// at their natural width so an outer scroll view can scroll them.
    var maxTextWidth: CGFloat? = nil
    /// When true each table scrolls horizontally on its own; when false tables
    /// render at natural width (the caller provides the horizontal scrolling).
    var scrollableTables: Bool = true

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            let blocks = MarkdownParser.blocks(from: markdown)
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                view(for: block)
            }
        }
        .textSelection(.enabled)
    }

    @ViewBuilder
    private func constrained<V: View>(_ view: V) -> some View {
        if let width = maxTextWidth {
            // An explicit width (not just a max) is required so `Text` wraps:
            // inside a horizontally-scrolling ScrollView the proposed width is
            // unspecified, and `maxWidth` alone lets the text lay out as one
            // ideal-width line that then gets truncated with "…".
            view.frame(width: width, alignment: .leading)
        } else {
            view.frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder
    private func view(for block: MarkdownBlock) -> some View {
        switch block {
        case let .heading(level, text):
            constrained(inline(text).font(headingFont(level)).bold())
        case let .paragraph(text):
            constrained(inline(text).fixedSize(horizontal: false, vertical: true))
        case let .bulletList(items):
            constrained(VStack(alignment: .leading, spacing: 3) {
                ForEach(items.indices, id: \.self) { idx in
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text("•"); inline(items[idx])
                    }
                }
            })
        case let .orderedList(items):
            constrained(VStack(alignment: .leading, spacing: 3) {
                ForEach(items.indices, id: \.self) { idx in
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text("\(idx + 1).").monospacedDigit(); inline(items[idx])
                    }
                }
            })
        case let .table(header, rows):
            if scrollableTables {
                ScrollView(.horizontal, showsIndicators: true) { tableView(header: header, rows: rows) }
            } else {
                tableView(header: header, rows: rows)
            }
        case let .codeBlock(code):
            constrained(
                Text(code)
                    .font(.system(.callout, design: .monospaced))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8)
                    .background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 6))
            )
        case .horizontalRule:
            Divider()
        case let .blockquote(lines):
            constrained(HStack(alignment: .top, spacing: 8) {
                Rectangle().fill(.secondary).frame(width: 3)
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(lines.indices, id: \.self) { inline(lines[$0]) }
                }
            })
        }
    }

    private func tableView(header: [String], rows: [[String]]) -> some View {
        Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 6) {
            GridRow {
                ForEach(header.indices, id: \.self) { inline(header[$0]).bold() }
            }
            Divider().gridCellColumns(max(header.count, 1))
            ForEach(rows.indices, id: \.self) { r in
                GridRow {
                    ForEach(header.indices, id: \.self) { c in
                        inline(c < rows[r].count ? rows[r][c] : "")
                    }
                }
            }
        }
        .padding(8)
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(.secondary.opacity(0.25)))
    }

    private func inline(_ string: String) -> Text {
        if let attributed = try? AttributedString(
            markdown: string,
            options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        ) {
            return Text(attributed)
        }
        return Text(string)
    }

    private func headingFont(_ level: Int) -> Font {
        switch level {
        case 1: return .title2
        case 2: return .title3
        case 3: return .headline
        default: return .subheadline
        }
    }
}
