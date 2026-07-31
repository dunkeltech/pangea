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
