// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Jan Gehring
//
// This file is part of Pangea. See the LICENSE file for details.

import Foundation

/// Parses todo markers in a note's plain text. Markers appear at the start of a
/// line (after optional whitespace) as either a checkbox glyph — ☐ (open) /
/// ☑ (done) — or the typed bracket form `[ ]` / `[/]` / `[x]`, which is
/// normalised into a glyph by the editor.
enum TodoParser {
    struct Stats: Equatable {
        let done: Int
        let total: Int
    }

    /// A detected checkbox marker at the start of a line.
    struct Marker: Equatable {
        /// Offset (in Characters) of the marker's first char, relative to the line start.
        let startOffset: Int
        /// Length of the marker: 1 for a glyph, 3 for the bracket form.
        let length: Int
        let isDone: Bool
    }

    static let openGlyph: Character = "☐"
    static let doneGlyph: Character = "☑"

    private static let doneGlyphs: Set<Character> = ["☑", "☒"]
    private static let doneBracketChars: Set<Character> = ["/", "x", "X"]

    /// Overall progress across all todo lines, or nil if there are none.
    static func stats(in text: String) -> Stats? {
        var done = 0
        var total = 0
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            guard let marker = marker(inLine: String(line)) else { continue }
            total += 1
            if marker.isDone { done += 1 }
        }
        return total == 0 ? nil : Stats(done: done, total: total)
    }

    /// Detects a checkbox marker at the beginning of a single line.
    static func marker(inLine line: String) -> Marker? {
        let chars = Array(line)
        var i = 0
        while i < chars.count, chars[i] == " " || chars[i] == "\t" { i += 1 }
        guard i < chars.count else { return nil }

        // Glyph form (single character).
        if chars[i] == openGlyph {
            return Marker(startOffset: i, length: 1, isDone: false)
        }
        if doneGlyphs.contains(chars[i]) {
            return Marker(startOffset: i, length: 1, isDone: true)
        }

        // Bracket form "[", status, "]".
        guard chars.count >= i + 3, chars[i] == "[", chars[i + 2] == "]" else { return nil }
        let status = chars[i + 1]
        if status == " " {
            return Marker(startOffset: i, length: 3, isDone: false)
        }
        if doneBracketChars.contains(status) {
            return Marker(startOffset: i, length: 3, isDone: true)
        }
        return nil
    }

    /// The glyph a marker should be represented by for the given state.
    static func glyph(forDone done: Bool) -> Character {
        done ? doneGlyph : openGlyph
    }
}
