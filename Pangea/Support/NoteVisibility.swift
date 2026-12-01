// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Jan Gehring
//
// This file is part of Pangea. See the LICENSE file for details.

import Foundation

/// Pure rule deciding whether a note's window should be shown: a note is
/// visible unless it belongs to a group that is currently hidden.
enum NoteVisibility {
    static func isVisible(note: Note, groups: [NoteGroup]) -> Bool {
        if note.isHidden { return false }
        guard let groupID = note.groupID else { return true }
        return groups.first { $0.id == groupID }?.isVisible ?? true
    }
}

/// Tracks note window IDs temporarily suppressed while the Overview window is
/// open, so closing the Overview restores only windows that were visible before
/// (plus any newly created or un-hidden notes).
struct OverviewWindowSuppression {
    private(set) var isActive = false
    private(set) var suppressedIDs: Set<UUID> = []

    /// Enters overview mode, recording currently visible window IDs. Returns
    /// `false` if already active so a repeated open does not overwrite state.
    @discardableResult
    mutating func begin(visibleNoteIDs: some Sequence<UUID>) -> Bool {
        guard !isActive else { return false }
        isActive = true
        suppressedIDs = Set(visibleNoteIDs)
        return true
    }

    /// Leaves overview mode and returns the note IDs to restore.
    mutating func end() -> Set<UUID> {
        guard isActive else { return [] }
        isActive = false
        let toRestore = suppressedIDs
        suppressedIDs.removeAll()
        return toRestore
    }

    /// Updates whether a note should be restored when overview closes.
    mutating func setEligible(_ eligible: Bool, for id: UUID) {
        guard isActive else { return }
        if eligible {
            suppressedIDs.insert(id)
        } else {
            suppressedIDs.remove(id)
        }
    }

    /// Removes a note from pending restoration (e.g. deleted, hidden, or
    /// explicitly revealed on the desktop).
    mutating func clear(_ id: UUID) {
        suppressedIDs.remove(id)
    }

    /// Clears all pending restorations (e.g. explicit "Hide all notes").
    mutating func clearAll() {
        suppressedIDs.removeAll()
    }
}
