// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Jan Gehring
//
// This file is part of Pangea. See the LICENSE file for details.

import Foundation

/// Pure full-text search over notes. Case-insensitive substring match across
/// all notes (visibility is irrelevant — hidden/grouped notes are searchable).
enum NoteSearch {
    static func filter(_ notes: [Note], query: String) -> [Note] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !needle.isEmpty else { return [] }
        return notes.filter { matches($0, needle: needle) }
    }

    /// Filters by text query and/or selected tags. A note matches if it has
    /// **any** of the selected tags. Returns empty when neither a query nor
    /// tags are given.
    static func filter(_ notes: [Note], query: String, tags: Set<String>) -> [Note] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !needle.isEmpty || !tags.isEmpty else { return [] }

        return notes.filter { note in
            if !tags.isEmpty {
                let noteTags = Set(TagParser.tags(in: note.content))
                guard !noteTags.isDisjoint(with: tags) else { return false }
            }
            if !needle.isEmpty {
                guard matches(note, needle: needle) else { return false }
            }
            return true
        }
    }

    private static func matches(_ note: Note, needle: String) -> Bool {
        note.content.lowercased().contains(needle)
            || note.title.lowercased().contains(needle)
    }

    /// A one-line preview of a note for the results list.
    static func snippet(for content: String) -> String {
        let firstLine = content
            .split(whereSeparator: \.isNewline)
            .first
            .map(String.init) ?? ""
        let trimmed = firstLine.trimmingCharacters(in: .whitespaces)
        return trimmed.isEmpty ? String(localized: "Empty note") : trimmed
    }

    /// Display title for lists and menus: whiteboards prefer their user-given
    /// name (falling back to "Whiteboard"); text notes use the first-line snippet.
    static func displayTitle(for note: Note) -> String {
        if note.noteKind == .whiteboard {
            return note.whiteboardTitle ?? String(localized: "Whiteboard")
        }
        return snippet(for: note.content)
    }
}
