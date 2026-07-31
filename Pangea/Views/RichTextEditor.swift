// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Jan Gehring
//
// This file is part of Pangea. See the LICENSE file for details.

import SwiftUI
import AppKit

/// Applies bold/italic/underline to an `NSTextView`'s selection (or typing
/// attributes when nothing is selected).
@MainActor
final class RichTextController: ObservableObject {
    weak var textView: NSTextView?

    func toggleBold() { toggleTrait(.boldFontMask) }
    func toggleItalic() { toggleTrait(.italicFontMask) }

    /// Inserts plain text at the note's cursor (replacing any selection), using
    /// the note's base typing attributes. Persists via `didChangeText`.
    func insertPlainText(_ string: String) {
        guard let textView else { return }
        let range = textView.selectedRange()
        if textView.shouldChangeText(in: range, replacementString: string) {
            textView.insertText(string, replacementRange: range)
        }
    }

    /// Removes bold/italic/underline from the selection (or the whole note when
    /// nothing is selected). Font family/size and colour stay at the note's base.
    func clearFormatting() {
        guard let textView, let storage = textView.textStorage else { return }
        var range = textView.selectedRange()
        if range.length == 0 { range = NSRange(location: 0, length: storage.length) }
        guard range.length > 0, textView.shouldChangeText(in: range, replacementString: nil) else { return }

        let manager = NSFontManager.shared
        storage.beginEditing()
        storage.enumerateAttribute(.font, in: range) { value, subRange, _ in
            guard let font = value as? NSFont else { return }
            var plain = manager.convert(font, toNotHaveTrait: .boldFontMask)
            plain = manager.convert(plain, toNotHaveTrait: .italicFontMask)
            storage.addAttribute(.font, value: plain, range: subRange)
        }
        storage.removeAttribute(.underlineStyle, range: range)
        storage.endEditing()
        textView.didChangeText()
    }

    func toggleUnderline() {
        guard let textView, let storage = textView.textStorage else { return }
        let range = textView.selectedRange()
        if range.length == 0 {
            let current = (textView.typingAttributes[.underlineStyle] as? Int) ?? 0
            textView.typingAttributes[.underlineStyle] = current == 0 ? NSUnderlineStyle.single.rawValue : 0
            return
        }
        var allUnderlined = true
        storage.enumerateAttribute(.underlineStyle, in: range) { value, _, _ in
            if ((value as? Int) ?? 0) == 0 { allUnderlined = false }
        }
        storage.beginEditing()
        storage.addAttribute(.underlineStyle,
                             value: allUnderlined ? 0 : NSUnderlineStyle.single.rawValue,
                             range: range)
        storage.endEditing()
        textView.didChangeText()
    }

    private func toggleTrait(_ trait: NSFontTraitMask) {
        guard let textView, let storage = textView.textStorage else { return }
        let manager = NSFontManager.shared
        let fallback = (textView.typingAttributes[.font] as? NSFont)
            ?? textView.font ?? .systemFont(ofSize: NSFont.systemFontSize)
        let range = textView.selectedRange()

        if range.length == 0 {
            let has = manager.traits(of: fallback).contains(trait)
            textView.typingAttributes[.font] = has
                ? manager.convert(fallback, toNotHaveTrait: trait)
                : manager.convert(fallback, toHaveTrait: trait)
            return
        }

        var allHave = true
        storage.enumerateAttribute(.font, in: range) { value, _, _ in
            let font = (value as? NSFont) ?? fallback
            if !manager.traits(of: font).contains(trait) { allHave = false }
        }
        storage.beginEditing()
        storage.enumerateAttribute(.font, in: range) { value, subRange, _ in
            let font = (value as? NSFont) ?? fallback
            let newFont = allHave
                ? manager.convert(font, toNotHaveTrait: trait)
                : manager.convert(font, toHaveTrait: trait)
            storage.addAttribute(.font, value: newFont, range: subRange)
        }
        storage.endEditing()
        textView.didChangeText()
    }
}

/// NSTextView that routes ⌘B / ⌘I / ⌘U to the formatting controller.
final class PangeaTextView: NSTextView {
    weak var controller: RichTextController?
    var autoListEnabled = true

    /// Continues bullet/numbered lists on Return; an empty item ends the list.
    override func insertNewline(_ sender: Any?) {
        if autoListEnabled, handleListContinuation() { return }
        super.insertNewline(sender)
    }

    private func handleListContinuation() -> Bool {
        guard let storage = textStorage else { return false }
        let nsText = storage.string as NSString
        let lineRange = nsText.lineRange(for: NSRange(location: selectedRange().location, length: 0))
        let line = nsText.substring(with: lineRange)
        guard let info = ListParser.lineInfo(line) else { return false }

        if info.contentIsEmpty {
            // End the list: strip the marker, stay on the now-empty line.
            let removeRange = NSRange(location: lineRange.location, length: info.markerLength)
            if shouldChangeText(in: removeRange, replacementString: "") {
                storage.replaceCharacters(in: removeRange, with: "")
                didChangeText()
            }
            setSelectedRange(NSRange(location: lineRange.location, length: 0))
        } else {
            let prefix = "\n" + ListParser.continuationPrefix(for: info.marker)
            insertText(prefix, replacementRange: selectedRange())
        }
        return true
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
           let key = event.charactersIgnoringModifiers?.lowercased() {
            switch key {
            case "b": controller?.toggleBold(); return true
            case "i": controller?.toggleItalic(); return true
            case "u": controller?.toggleUnderline(); return true
            default: break
            }
        }
        return super.performKeyEquivalent(with: event)
    }

    /// A click on a `[ ]` / `[/]` marker toggles it; clicks elsewhere edit normally.
    override func mouseDown(with event: NSEvent) {
        if toggleTodoMarker(at: event) { return }
        super.mouseDown(with: event)
    }

    private func toggleTodoMarker(at event: NSEvent) -> Bool {
        guard let layoutManager, let textContainer, let storage = textStorage else { return false }

        var point = convert(event.locationInWindow, from: nil)
        point.x -= textContainerOrigin.x
        point.y -= textContainerOrigin.y

        let glyphIndex = layoutManager.glyphIndex(for: point, in: textContainer)
        let charIndex = layoutManager.characterIndexForGlyph(at: glyphIndex)
        let text = storage.string as NSString
        guard charIndex < text.length else { return false }

        let lineRange = text.lineRange(for: NSRange(location: charIndex, length: 0))
        let line = text.substring(with: lineRange)
        guard let marker = TodoParser.marker(inLine: line) else { return false }

        // Only treat as a checkbox click if the click landed on the marker itself.
        let clickOffsetInLine = charIndex - lineRange.location
        guard clickOffsetInLine >= marker.startOffset,
              clickOffsetInLine <= marker.startOffset + marker.length else { return false }

        let markerRange = NSRange(location: lineRange.location + marker.startOffset, length: marker.length)
        guard shouldChangeText(in: markerRange, replacementString: nil) else { return false }
        let newGlyph = String(TodoParser.glyph(forDone: !marker.isDone))
        let attributes = storage.attributes(at: markerRange.location, effectiveRange: nil)
        storage.replaceCharacters(in: markerRange, with: NSAttributedString(string: newGlyph, attributes: attributes))
        setSelectedRange(NSRange(location: markerRange.location + 1, length: 0))
        didChangeText()
        return true
    }
}

/// A rich-text note editor. Persists RTF to `note.rtfData` and a plain-text
/// mirror to `note.content` (for search + embeddings).
struct RichTextEditor: NSViewRepresentable {
    let note: Note
    let controller: RichTextController
    let fontName: String
    let fontSize: CGFloat
    let isDarkText: Bool
    let autoList: Bool
    var onChange: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let textView = PangeaTextView()
        textView.controller = controller
        textView.delegate = context.coordinator
        textView.isRichText = true
        textView.allowsUndo = true
        // Keep Markdown intact: no smart-dash/quote or auto text replacement.
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.drawsBackground = false
        textView.backgroundColor = .clear
        textView.textContainerInset = NSSize(width: 8, height: 10)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.minSize = .zero
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.containerSize = NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude)

        if let data = note.rtfData,
           let attributed = NSAttributedString(rtf: data, documentAttributes: nil) {
            textView.textStorage?.setAttributedString(attributed)
        } else if !note.content.isEmpty {
            textView.string = note.content
        }

        textView.autoListEnabled = autoList
        controller.textView = textView
        applyAppearance(to: textView)
        // Legacy notes with "[ ]" show glyphs immediately.
        context.coordinator.normalizeMarkers(in: textView)
        context.coordinator.lastKey = appearanceKey
        context.coordinator.lastWrittenRTF = note.rtfData

        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.backgroundColor = .clear
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.documentView = textView
        return scroll
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        guard let textView = scrollView.documentView as? PangeaTextView else { return }
        context.coordinator.parent = self
        textView.controller = controller
        textView.autoListEnabled = autoList
        controller.textView = textView
        if context.coordinator.lastKey != appearanceKey {
            applyAppearance(to: textView)
            context.coordinator.lastKey = appearanceKey
        }
        reloadIfChangedExternally(textView, context: context)
    }

    /// When the same note is edited elsewhere (e.g. the overview board and the
    /// sticky window are open at once), refresh this editor from the model —
    /// but only while it is not the one being typed in, so we never clobber a
    /// live edit.
    private func reloadIfChangedExternally(_ textView: NSTextView, context: Context) {
        guard note.rtfData != context.coordinator.lastWrittenRTF,
              textView.window?.firstResponder !== textView else { return }
        if let data = note.rtfData,
           let attributed = NSAttributedString(rtf: data, documentAttributes: nil) {
            textView.textStorage?.setAttributedString(attributed)
        } else {
            textView.string = note.content
        }
        applyAppearance(to: textView)
        context.coordinator.normalizeMarkers(in: textView)
        context.coordinator.lastWrittenRTF = note.rtfData
    }

    private var textColor: NSColor { isDarkText ? .black : .white }
    private var appearanceKey: String { "\(fontName)|\(fontSize)|\(isDarkText)" }
    private func baseFont() -> NSFont { NSFont(name: fontName, size: fontSize) ?? .systemFont(ofSize: fontSize) }

    /// Re-applies the configured base font (preserving bold/italic) and text
    /// colour to the whole note — called on load and when settings change.
    private func applyAppearance(to textView: NSTextView) {
        let manager = NSFontManager.shared
        let base = baseFont()
        textView.typingAttributes[.font] = base
        textView.typingAttributes[.foregroundColor] = textColor
        textView.insertionPointColor = textColor

        guard let storage = textView.textStorage, storage.length > 0 else { return }
        let full = NSRange(location: 0, length: storage.length)
        storage.beginEditing()
        storage.enumerateAttribute(.font, in: full) { value, subRange, _ in
            let traits = manager.traits(of: (value as? NSFont) ?? base)
            var newFont = base
            if traits.contains(.boldFontMask) { newFont = manager.convert(newFont, toHaveTrait: .boldFontMask) }
            if traits.contains(.italicFontMask) { newFont = manager.convert(newFont, toHaveTrait: .italicFontMask) }
            storage.addAttribute(.font, value: newFont, range: subRange)
        }
        storage.addAttribute(.foregroundColor, value: textColor, range: full)
        storage.endEditing()
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: RichTextEditor
        var lastKey = ""
        /// The RTF this editor last wrote to (or loaded from) the model. Lets
        /// `updateNSView` detect edits that came from a *different* editor of the
        /// same note and reload, without reacting to its own writes.
        var lastWrittenRTF: Data?
        private var isNormalizing = false

        init(_ parent: RichTextEditor) { self.parent = parent }

        func textDidChange(_ notification: Notification) {
            guard !isNormalizing,
                  let textView = notification.object as? NSTextView,
                  let storage = textView.textStorage else { return }
            normalizeMarkers(in: textView)
            let full = NSRange(location: 0, length: storage.length)
            parent.note.rtfData = storage.rtf(from: full, documentAttributes: [:])
            parent.note.content = storage.string
            parent.note.updatedAt = Date()
            lastWrittenRTF = parent.note.rtfData
            parent.onChange()
        }

        /// Replaces any typed bracket markers (`[ ]` / `[/]` / `[x]`) at line
        /// starts with the corresponding checkbox glyph, keeping the caret sane.
        func normalizeMarkers(in textView: NSTextView) {
            guard let storage = textView.textStorage else { return }
            let nsText = storage.string as NSString
            let autoList = parent.autoList

            // Collect line-start replacements: checkbox brackets → glyph, and
            // (when enabled) leading "* " → "• ".
            var replacements: [(range: NSRange, string: String)] = []
            var lineStart = 0
            while lineStart < nsText.length {
                let lineRange = nsText.lineRange(for: NSRange(location: lineStart, length: 0))
                let line = nsText.substring(with: lineRange)
                if let marker = TodoParser.marker(inLine: line), marker.length == 3 {
                    let range = NSRange(location: lineRange.location + marker.startOffset, length: 3)
                    replacements.append((range, String(TodoParser.glyph(forDone: marker.isDone))))
                } else if autoList, let starOffset = ListParser.leadingStarOffset(in: line) {
                    let range = NSRange(location: lineRange.location + starOffset, length: 1)
                    replacements.append((range, "•"))
                }
                lineStart = NSMaxRange(lineRange)
            }
            guard !replacements.isEmpty else { return }

            isNormalizing = true
            var caret = textView.selectedRange().location
            // Apply back-to-front so earlier offsets stay valid.
            for replacement in replacements.reversed() {
                let attributes = storage.attributes(at: replacement.range.location, effectiveRange: nil)
                if textView.shouldChangeText(in: replacement.range, replacementString: replacement.string) {
                    storage.replaceCharacters(in: replacement.range,
                                              with: NSAttributedString(string: replacement.string, attributes: attributes))
                    textView.didChangeText()
                }
                if caret > replacement.range.location {
                    caret += (replacement.string.count - replacement.range.length)
                }
            }
            let clampedCaret = min(max(0, caret), storage.length)
            textView.setSelectedRange(NSRange(location: clampedCaret, length: 0))
            isNormalizing = false
        }
    }
}
