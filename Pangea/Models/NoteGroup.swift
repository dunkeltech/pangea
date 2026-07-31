// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Jan Gehring
//
// This file is part of Pangea. See the LICENSE file for details.

import Foundation
import SwiftData

/// A flat group of notes. Groups can be shown/hidden as a whole (M2).
/// Named `NoteGroup` because `Group` collides with SwiftUI's `Group`.
@Model
final class NoteGroup {
    var id: UUID
    var name: String
    var isVisible: Bool
    var defaultColorHex: String?
    var sortOrder: Int

    init(name: String, isVisible: Bool = true, defaultColorHex: String? = nil, sortOrder: Int = 0) {
        self.id = UUID()
        self.name = name
        self.isVisible = isVisible
        self.defaultColorHex = defaultColorHex
        self.sortOrder = sortOrder
    }
}
