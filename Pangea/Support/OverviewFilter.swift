// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Jan Gehring
//
// This file is part of Pangea. See the LICENSE file for details.

import Foundation

/// Which slice of notes the overview board is showing.
enum OverviewScope: Hashable {
    case all
    case ungrouped
    case group(UUID)
    case hidden
}

/// Pure filtering for the overview board: scope + text + tags. Kept free of
/// SwiftUI/SwiftData so it can be unit-tested directly.
///
/// Note: the board is a library, so scopes deliberately ignore *group*
/// visibility (which only declutters the desktop). Only individually hidden
/// notes (`isHidden`) are held back — they live under the `.hidden` scope.
enum OverviewFilter {
    static func notes(
        _ all: [Note],
        scope: OverviewScope,
        query: String,
        tags: Set<String>
    ) -> [Note] {
        let scoped = all.filter { note in
            switch scope {
            case .all:
                return !note.isHidden
            case .ungrouped:
                return note.groupID == nil && !note.isHidden
            case .group(let id):
                return note.groupID == id
            case .hidden:
                return note.isHidden
            }
        }

        let hasQuery = !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        guard hasQuery || !tags.isEmpty else { return scoped }
        return NoteSearch.filter(scoped, query: query, tags: tags)
    }
}
