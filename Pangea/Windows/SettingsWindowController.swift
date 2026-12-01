// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Jan Gehring
//
// This file is part of Pangea. See the LICENSE file for details.

import AppKit
import SwiftUI

@MainActor
final class SettingsWindowController {
    private let settings: AISettings
    private let appearance: AppearanceSettings
    private let behavior: BehaviorSettings
    private let miroAuth: MiroAuth
    private let googleAuth: GoogleAuth
    private let profileManager: ProfileManager
    private let onEmbeddingModelChanged: () -> Void
    private let onHotkeyChanged: (HotkeyCombo) -> Void
    private let onChatHotkeyChanged: (HotkeyCombo) -> Void
    private let onNewNoteHotkeyChanged: (HotkeyCombo) -> Void
    private let onResearchHotkeyChanged: (HotkeyCombo) -> Void
    private let onOverviewHotkeyChanged: (HotkeyCombo) -> Void
    private var window: NSWindow?

    init(
        settings: AISettings,
        appearance: AppearanceSettings,
        behavior: BehaviorSettings,
        miroAuth: MiroAuth,
        googleAuth: GoogleAuth,
        profileManager: ProfileManager,
        onEmbeddingModelChanged: @escaping () -> Void,
        onHotkeyChanged: @escaping (HotkeyCombo) -> Void,
        onChatHotkeyChanged: @escaping (HotkeyCombo) -> Void,
        onNewNoteHotkeyChanged: @escaping (HotkeyCombo) -> Void,
        onResearchHotkeyChanged: @escaping (HotkeyCombo) -> Void,
        onOverviewHotkeyChanged: @escaping (HotkeyCombo) -> Void
    ) {
        self.settings = settings
        self.appearance = appearance
        self.behavior = behavior
        self.miroAuth = miroAuth
        self.googleAuth = googleAuth
        self.profileManager = profileManager
        self.onEmbeddingModelChanged = onEmbeddingModelChanged
        self.onHotkeyChanged = onHotkeyChanged
        self.onChatHotkeyChanged = onChatHotkeyChanged
        self.onNewNoteHotkeyChanged = onNewNoteHotkeyChanged
        self.onResearchHotkeyChanged = onResearchHotkeyChanged
        self.onOverviewHotkeyChanged = onOverviewHotkeyChanged
    }

    func show() {
        if window == nil {
            let root = SettingsView(
                settings: settings,
                appearance: appearance,
                behavior: behavior,
                miroAuth: miroAuth,
                googleAuth: googleAuth,
                profileManager: profileManager,
                onEmbeddingModelChanged: onEmbeddingModelChanged,
                onHotkeyChanged: onHotkeyChanged,
                onChatHotkeyChanged: onChatHotkeyChanged,
                onNewNoteHotkeyChanged: onNewNoteHotkeyChanged,
                onResearchHotkeyChanged: onResearchHotkeyChanged,
                onOverviewHotkeyChanged: onOverviewHotkeyChanged
            )
            let window = NSWindow(contentViewController: NSHostingController(rootView: root))
            window.title = String(localized: "Settings")
            window.styleMask = [.titled, .closable]
            window.isReleasedWhenClosed = false
            self.window = window
        }
        window?.center()
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
}
