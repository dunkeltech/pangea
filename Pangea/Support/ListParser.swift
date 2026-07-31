// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Jan Gehring
//
// This file is part of Pangea. See the LICENSE file for details.

import Foundation

/// Pure logic for auto-continuing bullet (`•`/`*`) and numbered (`1.`) lists.
enum ListParser {
    enum Marker: Equatable {
        case bullet
        case numbered(Int)
    }

    struct LineInfo: Equatable {
        /// Number of leading characters forming the marker (indent + bullet/number
        /// + one trailing space).
        let markerLength: Int
        let marker: Marker
        /// True when the line has no content after the marker.
        let contentIsEmpty: Bool
    }

    /// Detects a list marker at the start of a line. A marker requires a trailing
    /// space (so `*bold` or `1.5` are not treated as lists).
    static func lineInfo(_ rawLine: String) -> LineInfo? {
        var line = rawLine
        while let last = line.last, last == "\n" || last == "\r" { line.removeLast() }

        let chars = Array(line)
        var i = 0
        while i < chars.count, chars[i] == " " || chars[i] == "\t" { i += 1 }
        guard i < chars.count else { return nil }

        // Bullet: • or *
        if chars[i] == "•" || chars[i] == "*" {
            var length = i + 1
            guard length < chars.count, chars[length] == " " else { return nil }
            length += 1
            let content = String(chars[length...]).trimmingCharacters(in: .whitespaces)
            return LineInfo(markerLength: length, marker: .bullet, contentIsEmpty: content.isEmpty)
        }

        // Numbered: <digits>.
        var j = i
        while j < chars.count, chars[j].isNumber { j += 1 }
        guard j > i, j < chars.count, chars[j] == "." else { return nil }
        var length = j + 1
        guard length < chars.count, chars[length] == " " else { return nil }
        length += 1
        let number = Int(String(chars[i..<j])) ?? 0
        let content = String(chars[length...]).trimmingCharacters(in: .whitespaces)
        return LineInfo(markerLength: length, marker: .numbered(number), contentIsEmpty: content.isEmpty)
    }

    /// The prefix a new list item should start with.
    static func continuationPrefix(for marker: Marker) -> String {
        switch marker {
        case .bullet: return "• "
        case .numbered(let n): return "\(n + 1). "
        }
    }

    /// Offset of a leading `*` that should be turned into a `•` (only when
    /// followed by a space), or nil.
    static func leadingStarOffset(in rawLine: String) -> Int? {
        let chars = Array(rawLine)
        var i = 0
        while i < chars.count, chars[i] == " " || chars[i] == "\t" { i += 1 }
        guard i + 1 < chars.count, chars[i] == "*", chars[i + 1] == " " else { return nil }
        return i
    }
}
