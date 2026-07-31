// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Jan Gehring
//
// This file is part of Pangea. See the LICENSE file for details.

import AppKit
import SwiftUI

/// Owns one research-assistant window per note. The conversation lives as long
/// as its window is open.
@MainActor
final class NoteAssistantWindowController: NSObject, NSWindowDelegate {
    private let service: NoteAssistantService
    private var windows: [UUID: NSWindow] = [:]

    init(service: NoteAssistantService) {
        self.service = service
        super.init()
    }

    func open(note: Note, onInsert: @escaping (String) -> Void, onCreateNote: @escaping (String) -> Void) {
        present(note: note, title: String(localized: "AI Research"), root: AssistantView(
            service: service,
            contextProvider: { note.content },
            answerActions: [
                AssistantAnswerAction(title: String(localized: "Insert into note"), systemImage: "arrow.down.doc", handler: onInsert),
                AssistantAnswerAction(title: String(localized: "Save as note"), systemImage: "note.text.badge.plus", handler: onCreateNote)
            ]
        ))
    }

    /// Opens the assistant for a whiteboard: context is the diagram-as-text, and
    /// answers can be inserted as a node or saved as a new note.
    func openWhiteboard(note: Note,
                        diagramText: @escaping () -> String,
                        onInsertNode: @escaping (String) -> Void,
                        onCreateNote: @escaping (String) -> Void) {
        present(note: note, title: String(localized: "AI Research (Whiteboard)"), root: AssistantView(
            service: service,
            contextProvider: { diagramText() },
            answerActions: [
                AssistantAnswerAction(title: String(localized: "Insert as node"), systemImage: "plus.rectangle.on.rectangle", handler: onInsertNode),
                AssistantAnswerAction(title: String(localized: "Save as note"), systemImage: "note.text.badge.plus", handler: onCreateNote)
            ]
        ))
    }

    /// Shared: one window per note id; front an existing one, else build it.
    private func present(note: Note, title: String, root: AssistantView) {
        if let existing = windows[note.id] {
            existing.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        let window = NSWindow(contentViewController: NSHostingController(rootView: root))
        window.title = title
        window.styleMask = [.titled, .closable, .resizable]
        window.setContentSize(NSSize(width: 480, height: 600))
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.center()
        windows[note.id] = window
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }
        windows = windows.filter { $0.value !== window }
    }
}
