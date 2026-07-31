// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Jan Gehring
//
// This file is part of Pangea. See the LICENSE file for details.

import AppKit

/// A borderless, draggable window for a single note.
///
/// Borderless windows cannot become key by default, which breaks text input —
/// the crucial fix (spec §3.1) is overriding `canBecomeKey`/`canBecomeMain`.
final class NoteWindow: NSPanel {
    /// The note this window presents.
    let noteID: UUID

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
}
