// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Jan Gehring
//
// This file is part of Pangea. See the LICENSE file for details.

import Foundation

/// Derives tags from note text: a `#tag` written in a note *is* the tag.
/// A tag is a `#` at a word boundary (start of text or after whitespace),
/// followed by one or more tag characters (letters, digits, `_`, `-`).
enum TagParser {
    private static func isTagChar(_ c: Character) -> Bool {
        c.isLetter || c.isNumber || c == "_" || c == "-"
    }

    /// Lowercased, unique tags in order of first appearance.
    static func tags(in text: String) -> [String] {
        var result: [String] = []
        var seen = Set<String>()
        let chars = Array(text)
        var i = 0
        while i < chars.count {
            if chars[i] == "#" {
                let atBoundary = i == 0 || chars[i - 1].isWhitespace
                if atBoundary {
                    var j = i + 1
                    while j < chars.count, isTagChar(chars[j]) { j += 1 }
                    if j > i + 1 {
                        let tag = String(chars[(i + 1)..<j]).lowercased()
                        if seen.insert(tag).inserted { result.append(tag) }
                    }
                    i = j
                    continue
                }
            }
            i += 1
        }
        return result
    }

    /// Whether a note's text contains the given (lowercased) tag.
    static func hasTag(_ tag: String, in text: String) -> Bool {
        tags(in: text).contains(tag.lowercased())
    }

    /// Union of all tags across notes, sorted.
    static func allTags(in notes: [Note]) -> [String] {
        var set = Set<String>()
        for note in notes {
            for tag in tags(in: note.content) { set.insert(tag) }
        }
        return set.sorted()
    }
}
