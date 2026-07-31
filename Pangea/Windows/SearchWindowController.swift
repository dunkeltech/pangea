// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Jan Gehring
//
// This file is part of Pangea. See the LICENSE file for details.

import AppKit
import SwiftData
import SwiftUI

/// Owns the single, reusable Spotlight-style search panel.
@MainActor
final class SearchWindowController: NSObject, NSWindowDelegate {
    private let modelContainer: ModelContainer
    private let onSelect: (UUID) -> Void
    private var panel: NSPanel?

    init(modelContainer: ModelContainer, onSelect: @escaping (UUID) -> Void) {
        self.modelContainer = modelContainer
        self.onSelect = onSelect
        super.init()
    }

    /// Shows the panel if hidden, hides it if already visible.
    func toggle() {
        if panel != nil {
            hide()
        } else {
            show()
        }
    }

    func show() {
        // Rebuild each time so SwiftUI's `onAppear` re-runs and re-requests focus.
        let panel = makePanel()
        self.panel = panel
        positionOnScreen(panel)
        // Accessory apps must activate *before* the panel can become key.
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
    }

    func hide() {
        panel?.delegate = nil
        panel?.orderOut(nil)
        panel = nil
    }

    // MARK: - Building

    private func makePanel() -> NSPanel {
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 540, height: 64),
            styleMask: [.titled, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.isMovableByWindowBackground = true
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.standardWindowButton(.closeButton)?.isHidden = true
        panel.standardWindowButton(.miniaturizeButton)?.isHidden = true
        panel.standardWindowButton(.zoomButton)?.isHidden = true
        panel.delegate = self

        let root = SearchView(
            onSelect: { [weak self] id in self?.onSelect(id) },
            onClose: { [weak self] in self?.hide() }
        )
        .modelContainer(modelContainer)

        let hosting = NSHostingController(rootView: root)
        hosting.sizingOptions = [.preferredContentSize] // window follows content height
        panel.contentViewController = hosting
        return panel
    }

    private func positionOnScreen(_ panel: NSPanel) {
        guard let screen = NSScreen.main else { return }
        let size = panel.frame.size
        let x = screen.frame.midX - size.width / 2
        let y = screen.frame.midY + screen.frame.height * 0.18
        panel.setFrameOrigin(NSPoint(x: x, y: y))
    }

    // MARK: - NSWindowDelegate

    func windowDidResignKey(_ notification: Notification) {
        // Spotlight-like: dismiss when focus moves elsewhere.
        hide()
    }
}
