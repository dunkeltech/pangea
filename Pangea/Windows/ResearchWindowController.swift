// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Jan Gehring
//
// This file is part of Pangea. See the LICENSE file for details.

import AppKit
import SwiftUI

/// Owns the single general research-assistant window (no note context). Answers
/// can be saved as new notes.
@MainActor
final class ResearchWindowController: NSObject, NSWindowDelegate {
    private let service: NoteAssistantService
    /// Creates a new note from an answer's text.
    var onCreateNote: ((String) -> Void)?
    private var window: NSWindow?

    init(service: NoteAssistantService) {
        self.service = service
        super.init()
    }

    func open() {
        if let window {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let root = AssistantView(
            service: service,
            contextProvider: { nil },
            answerActions: [
                AssistantAnswerAction(title: String(localized: "Save as note"), systemImage: "note.text.badge.plus") { [weak self] text in
                    self?.onCreateNote?(text)
                }
            ]
        )
        let window = NSWindow(contentViewController: NSHostingController(rootView: root))
        window.title = String(localized: "AI Research")
        window.styleMask = [.titled, .closable, .resizable]
        window.setContentSize(NSSize(width: 520, height: 640))
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.center()
        self.window = window

        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func windowWillClose(_ notification: Notification) {
        if (notification.object as? NSWindow) === window { window = nil }
    }
}
