// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Jan Gehring
//
// This file is part of Pangea. See the LICENSE file for details.

import Foundation
import Observation

/// Global note appearance: font family and size (spec §6 settings).
@MainActor
@Observable
final class AppearanceSettings {
    var fontName: String { didSet { defaults.set(fontName, forKey: Keys.fontName) } }
    var fontSize: Double { didSet { defaults.set(fontSize, forKey: Keys.fontSize) } }
    /// Whether typing `* ` / `1. ` auto-creates and continues lists.
    var autoListFormatting: Bool { didSet { defaults.set(autoListFormatting, forKey: Keys.autoList) } }

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.fontName = defaults.string(forKey: Keys.fontName) ?? "Helvetica Neue"
        self.fontSize = (defaults.object(forKey: Keys.fontSize) as? Double) ?? 14
        self.autoListFormatting = (defaults.object(forKey: Keys.autoList) as? Bool) ?? true
    }

    private enum Keys {
        static let fontName = "appearance.fontName"
        static let fontSize = "appearance.fontSize"
        static let autoList = "appearance.autoListFormatting"
    }
}
