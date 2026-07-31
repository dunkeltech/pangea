// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Jan Gehring
//
// This file is part of Pangea. See the LICENSE file for details.

import SwiftUI
import AppKit

/// Multiline text input for the assistant whose paste is intercepted: pasting
/// an image/PDF attaches it instead of inserting text. Return sends, Shift+Return
/// inserts a newline. Reports its content height so SwiftUI can grow it.
struct AssistantInput: NSViewRepresentable {
    @Binding var text: String
    var placeholder: String
    var onSend: () -> Void
    /// Returns true if the paste was handled as an attachment (so text paste is skipped).
    var onPasteAttachment: () -> Bool
    var onHeightChange: (CGFloat) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let textView = PasteTextView()
        textView.delegate = context.coordinator
        textView.onPasteAttachment = onPasteAttachment
        textView.placeholderString = placeholder
        textView.font = .systemFont(ofSize: NSFont.systemFontSize)
        textView.isRichText = false
        textView.isEditable = true
        textView.isSelectable = true
        textView.allowsUndo = true
        textView.drawsBackground = false
        textView.textContainerInset = NSSize(width: 4, height: 6)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.textContainer?.widthTracksTextView = true
        textView.autoresizingMask = [.width]
        textView.string = text

        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = false
        scroll.documentView = textView
        DispatchQueue.main.async {
            context.coordinator.reportHeight(textView)
            textView.window?.makeFirstResponder(textView) // focus so ⌘V hits our paste
        }
        return scroll
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        guard let textView = scrollView.documentView as? PasteTextView else { return }
        context.coordinator.parent = self
        textView.onPasteAttachment = onPasteAttachment
        if textView.string != text {
            textView.string = text
            context.coordinator.reportHeight(textView)
        }
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: AssistantInput
        init(_ parent: AssistantInput) { self.parent = parent }

        func textDidChange(_ notification: Notification) {
            guard let textView = notification.object as? NSTextView else { return }
            parent.text = textView.string
            reportHeight(textView)
        }

        func textView(_ textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            if commandSelector == #selector(NSResponder.insertNewline(_:)) {
                let shift = NSApp.currentEvent?.modifierFlags.contains(.shift) ?? false
                if !shift { parent.onSend(); return true }
            }
            return false
        }

        func reportHeight(_ textView: NSTextView) {
            guard let layoutManager = textView.layoutManager, let container = textView.textContainer else { return }
            layoutManager.ensureLayout(for: container)
            let height = layoutManager.usedRect(for: container).height + textView.textContainerInset.height * 2
            parent.onHeightChange(height)
        }
    }
}

final class PasteTextView: NSTextView {
    var onPasteAttachment: (() -> Bool)?
    var placeholderString: String = ""

    override func paste(_ sender: Any?) {
        if onPasteAttachment?() == true { return }
        super.paste(sender)
    }

    // Belt-and-suspenders: intercept ⌘V before menu/paste routing.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
           event.charactersIgnoringModifiers?.lowercased() == "v",
           onPasteAttachment?() == true {
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard string.isEmpty, !placeholderString.isEmpty else { return }
        let attributes: [NSAttributedString.Key: Any] = [
            .foregroundColor: NSColor.placeholderTextColor,
            .font: font ?? .systemFont(ofSize: NSFont.systemFontSize)
        ]
        placeholderString.draw(at: NSPoint(x: textContainerInset.width + 5, y: textContainerInset.height),
                               withAttributes: attributes)
    }
}
