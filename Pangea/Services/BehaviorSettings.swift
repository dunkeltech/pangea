// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Jan Gehring
//
// This file is part of Pangea. See the LICENSE file for details.

import Foundation
import Observation

/// Per-profile behavior preferences (stored in the active profile's UserDefaults).
@MainActor
@Observable
final class BehaviorSettings {
    /// Whether Pangea opens the overview window on launch instead of individual note windows.
    var startInOverview: Bool {
        didSet { defaults.set(startInOverview, forKey: Keys.startInOverview) }
    }

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.startInOverview = defaults.bool(forKey: Keys.startInOverview)
    }

    private enum Keys {
        static let startInOverview = "behavior.startInOverview"
    }
}
