// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Jan Gehring
//
// This file is part of Pangea. See the LICENSE file for details.

import AppKit
import SwiftData
import SwiftUI

/// Owns the single overview/board window — a library of all notes with inline
/// editing. Reuses the existing note windows via the injected actions so the
/// desktop stickies stay in sync.
@MainActor
final class OverviewWindowController: NSObject, NSWindowDelegate {
    private let modelContainer: ModelContainer
    private let appearanceSettings: AppearanceSettings
    private let aiSettings: AISettings
    private let miroExport: MiroExportService
    private let googleDocs: GoogleDocService
    private let actions: OverviewActions
    private var window: NSWindow?
    private var lastReportedVisibility = false

    /// Called whenever the overview window transitions between hidden/closed and visible.
    var onVisibilityChanged: ((Bool) -> Void)?

    init(
        modelContainer: ModelContainer,
        appearanceSettings: AppearanceSettings,
        aiSettings: AISettings,
        miroExport: MiroExportService,
        googleDocs: GoogleDocService,
        actions: OverviewActions
    ) {
        self.modelContainer = modelContainer
        self.appearanceSettings = appearanceSettings
        self.aiSettings = aiSettings
        self.miroExport = miroExport
        self.googleDocs = googleDocs
        self.actions = actions
        super.init()
    }

    /// Whether the overview window is currently on screen.
    var isVisible: Bool { window?.isVisible ?? false }

    /// Shows the window if hidden, hides it if already visible.
    func toggle() {
        if let window, window.isVisible {
            window.orderOut(nil)
            reportVisibility(false)
        } else {
            open()
        }
    }

    func open() {
        if let window {
            if window.isMiniaturized {
                window.deminiaturize(nil)
            }
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            reportVisibility(true)
            return
        }

        let root = OverviewView(actions: actions)
            .modelContainer(modelContainer)
            .environment(appearanceSettings)
            .environment(aiSettings)
            .environment(miroExport)
            .environment(googleDocs)

        let window = NSWindow(contentViewController: NSHostingController(rootView: root))
        window.title = String(localized: "Overview")
        window.styleMask = [.titled, .closable, .resizable, .miniaturizable]
        window.toolbarStyle = .unified
        window.setContentSize(NSSize(width: 900, height: 620))
        window.setFrameAutosaveName("OverviewWindow")
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.center()
        self.window = window

        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        reportVisibility(true)
    }

    func windowWillClose(_ notification: Notification) {
        if (notification.object as? NSWindow) === window {
            window = nil
            reportVisibility(false)
        }
    }

    func windowDidMiniaturize(_ notification: Notification) {
        if (notification.object as? NSWindow) === window {
            reportVisibility(false)
        }
    }

    func windowDidDeminiaturize(_ notification: Notification) {
        if (notification.object as? NSWindow) === window {
            reportVisibility(true)
        }
    }

    private func reportVisibility(_ visible: Bool) {
        guard lastReportedVisibility != visible else { return }
        lastReportedVisibility = visible
        onVisibilityChanged?(visible)
    }
}
