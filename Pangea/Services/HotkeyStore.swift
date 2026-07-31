// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Jan Gehring
//
// This file is part of Pangea. See the LICENSE file for details.

import AppKit
import Carbon.HIToolbox

/// A global hotkey: a virtual key code plus Carbon modifier flags, with a
/// human-readable label for display.
struct HotkeyCombo: Equatable {
    var keyCode: UInt32
    var carbonModifiers: UInt32
    var display: String

    static let searchDefault = HotkeyCombo(
        keyCode: UInt32(kVK_Space),
        carbonModifiers: UInt32(cmdKey | shiftKey),
        display: "⌘⇧Space"
    )

    static let chatDefault = HotkeyCombo(
        keyCode: UInt32(kVK_ANSI_C),
        carbonModifiers: UInt32(cmdKey | shiftKey),
        display: "⌘⇧C"
    )

    static let newNoteDefault = HotkeyCombo(
        keyCode: UInt32(kVK_ANSI_N),
        carbonModifiers: UInt32(cmdKey | shiftKey),
        display: "⌘⇧N"
    )

    static let researchDefault = HotkeyCombo(
        keyCode: UInt32(kVK_ANSI_R),
        carbonModifiers: UInt32(cmdKey | shiftKey),
        display: "⌘⇧R"
    )

    static let overviewDefault = HotkeyCombo(
        keyCode: UInt32(kVK_ANSI_O),
        carbonModifiers: UInt32(cmdKey | shiftKey),
        display: "⌘⇧O"
    )
}

/// Distinguishes the global hotkeys.
enum HotkeyID {
    static let search: UInt32 = 1
    static let chat: UInt32 = 2
    static let newNote: UInt32 = 3
    static let research: UInt32 = 4
    static let overview: UInt32 = 5
}

/// Persists the user-configurable search hotkey.
enum HotkeyStore {
    private static var defaults: UserDefaults { .standard }

    static var searchHotkey: HotkeyCombo {
        get { load(prefix: "hotkey.search", fallback: .searchDefault) }
        set { store(newValue, prefix: "hotkey.search") }
    }

    static var chatHotkey: HotkeyCombo {
        get { load(prefix: "hotkey.chat", fallback: .chatDefault) }
        set { store(newValue, prefix: "hotkey.chat") }
    }

    static var newNoteHotkey: HotkeyCombo {
        get { load(prefix: "hotkey.newNote", fallback: .newNoteDefault) }
        set { store(newValue, prefix: "hotkey.newNote") }
    }

    static var researchHotkey: HotkeyCombo {
        get { load(prefix: "hotkey.research", fallback: .researchDefault) }
        set { store(newValue, prefix: "hotkey.research") }
    }

    static var overviewHotkey: HotkeyCombo {
        get { load(prefix: "hotkey.overview", fallback: .overviewDefault) }
        set { store(newValue, prefix: "hotkey.overview") }
    }

    private static func load(prefix: String, fallback: HotkeyCombo) -> HotkeyCombo {
        guard defaults.object(forKey: "\(prefix).keyCode") != nil else { return fallback }
        return HotkeyCombo(
            keyCode: UInt32(defaults.integer(forKey: "\(prefix).keyCode")),
            carbonModifiers: UInt32(defaults.integer(forKey: "\(prefix).modifiers")),
            display: defaults.string(forKey: "\(prefix).display") ?? fallback.display
        )
    }

    private static func store(_ combo: HotkeyCombo, prefix: String) {
        defaults.set(Int(combo.keyCode), forKey: "\(prefix).keyCode")
        defaults.set(Int(combo.carbonModifiers), forKey: "\(prefix).modifiers")
        defaults.set(combo.display, forKey: "\(prefix).display")
    }
}

extension NSEvent.ModifierFlags {
    /// Maps Cocoa modifier flags to Carbon modifier flags for RegisterEventHotKey.
    var carbonFlags: UInt32 {
        var flags: UInt32 = 0
        if contains(.command) { flags |= UInt32(cmdKey) }
        if contains(.shift) { flags |= UInt32(shiftKey) }
        if contains(.option) { flags |= UInt32(optionKey) }
        if contains(.control) { flags |= UInt32(controlKey) }
        return flags
    }

    /// Symbol prefix like `⌘⇧` for display.
    var symbolPrefix: String {
        var s = ""
        if contains(.control) { s += "⌃" }
        if contains(.option) { s += "⌥" }
        if contains(.shift) { s += "⇧" }
        if contains(.command) { s += "⌘" }
        return s
    }
}
