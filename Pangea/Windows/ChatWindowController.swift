// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Jan Gehring
//
// This file is part of Pangea. See the LICENSE file for details.

import AppKit
import SwiftData
import SwiftUI

/// Owns the KI-Chat as a floating overlay panel. Unlike the search overlay the
/// panel is kept alive across toggles so the conversation isn't lost, and it
/// does not auto-dismiss on focus loss.
@MainActor
final class ChatWindowController: NSObject {
    private let modelContainer: ModelContainer
    private let chatService: ChatService
    private let settings: AISettings
    private var panel: NSPanel?

    init(modelContainer: ModelContainer, chatService: ChatService, settings: AISettings) {
        self.modelContainer = modelContainer
        self.chatService = chatService
        self.settings = settings
        super.init()
    }

    /// Hotkey entry point: show/hide (no-op when AI is disabled).
    func toggle() {
        guard settings.isEnabled else { return }
        if let panel, panel.isVisible {
            hide()
        } else {
            show()
        }
    }

    func show() {
        guard settings.isEnabled else { return }
        let panel = panel ?? makePanel()
        self.panel = panel
        if !panel.isVisible { center(panel) }
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
    }

    func hide() {
        panel?.orderOut(nil)
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 460, height: 560),
            styleMask: [.titled, .fullSizeContentView, .resizable],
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

        let root = ChatView(chatService: chatService, onClose: { [weak self] in self?.hide() })
            .modelContainer(modelContainer)
        panel.contentViewController = NSHostingController(rootView: root)
        return panel
    }

    private func center(_ panel: NSPanel) {
        guard let screen = NSScreen.main else { return }
        let size = panel.frame.size
        let origin = NSPoint(
            x: screen.frame.midX - size.width / 2,
            y: screen.frame.midY - size.height / 2 + screen.frame.height * 0.05
        )
        panel.setFrameOrigin(origin)
    }
}
