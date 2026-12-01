// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Jan Gehring
//
// This file is part of Pangea. See the LICENSE file for details.

import AppKit

/// Bridges AppKit `undo:` / `redo:` menu actions from `NoteWindow` to the
/// active `WhiteboardModel` when focus sits outside the canvas (e.g. toolbar).
@MainActor
protocol WhiteboardUndoHandling: AnyObject {
    var canUndo: Bool { get }
    var canRedo: Bool { get }
    func undo()
    func redo()
}

/// A borderless, draggable window for a single note.
///
/// Borderless windows cannot become key by default, which breaks text input —
/// the crucial fix (spec §3.1) is overriding `canBecomeKey`/`canBecomeMain`.
final class NoteWindow: NSPanel {
    /// The note this window presents.
    let noteID: UUID
    /// Set by `DiagramCanvasView` when the note is a whiteboard.
    weak var whiteboardUndoHandler: (any WhiteboardUndoHandling)?

    init(noteID: UUID, contentRect: NSRect) {
        self.noteID = noteID
        super.init(
            contentRect: contentRect,
            styleMask: [.borderless, .resizable],
            backing: .buffered,
            defer: false
        )

        isMovableByWindowBackground = true
        hasShadow = true
        // Draw the paper look in SwiftUI; keep the window itself transparent so
        // the rounded corners render cleanly.
        isOpaque = false
        backgroundColor = .clear
        titlebarAppearsTransparent = true
        // Behave like a normal window: can be covered, lives on its own Space.
        level = .normal
        collectionBehavior = [.managed]
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        // Sensible minimum so the note stays usable.
        minSize = NSSize(width: 160, height: 120)
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    @objc func undo(_ sender: Any?) {
        whiteboardUndoHandler?.undo()
    }

    @objc func redo(_ sender: Any?) {
        whiteboardUndoHandler?.redo()
    }

    override func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        if let handler = whiteboardUndoHandler {
            switch menuItem.action {
            case Selector(("undo:")):
                return handler.canUndo
            case Selector(("redo:")):
                return handler.canRedo
            default:
                break
            }
        }
        return super.validateMenuItem(menuItem)
    }
}
