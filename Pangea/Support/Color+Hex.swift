// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Jan Gehring
//
// This file is part of Pangea. See the LICENSE file for details.

import SwiftUI
import AppKit

extension Color {
    /// Creates a colour from a `#RRGGBB` or `#RRGGBBAA` hex string.
    /// Falls back to white for malformed input.
    init(hex: String) {
        let (r, g, b, a) = Color.rgba(fromHex: hex)
        self = Color(.sRGB, red: r, green: g, blue: b, opacity: a)
    }

    /// Serialises the colour to an uppercase `#RRGGBB` string (sRGB).
    func toHex() -> String {
        let ns = NSColor(self).usingColorSpace(.sRGB) ?? .white
        let r = Int(round(ns.redComponent * 255))
        let g = Int(round(ns.greenComponent * 255))
        let b = Int(round(ns.blueComponent * 255))
        return String(format: "#%02X%02X%02X", r, g, b)
    }

    /// Parses a hex string into sRGB components in the 0...1 range.
    static func rgba(fromHex hex: String) -> (r: Double, g: Double, b: Double, a: Double) {
        NoteColor.rgba(fromHex: hex)
    }
}

enum NoteColor {
    /// Parses a `#RRGGBB` or `#RRGGBBAA` hex string into sRGB components in 0...1.
    static func rgba(fromHex hex: String) -> (r: Double, g: Double, b: Double, a: Double) {
        var s = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("#") { s.removeFirst() }
        var value: UInt64 = 0
        guard Scanner(string: s).scanHexInt64(&value) else { return (1, 1, 1, 1) }
        switch s.count {
        case 6:
            return (Double((value & 0xFF0000) >> 16) / 255,
                    Double((value & 0x00FF00) >> 8) / 255,
                    Double(value & 0x0000FF) / 255,
                    1)
        case 8:
            return (Double((value & 0xFF000000) >> 24) / 255,
                    Double((value & 0x00FF0000) >> 16) / 255,
                    Double((value & 0x0000FF00) >> 8) / 255,
                    Double(value & 0x000000FF) / 255)
        default:
            return (1, 1, 1, 1)
        }
    }

    /// Relative luminance (WCAG-style) of a hex colour, 0 (black) ... 1 (white).
    static func luminance(ofHex hex: String) -> Double {
        let (r, g, b, _) = rgba(fromHex: hex)
        func lin(_ c: Double) -> Double {
            c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * lin(r) + 0.7152 * lin(g) + 0.0722 * lin(b)
    }

    /// Readable text colour (black or white) for a given background hex.
    static func textColor(forHex hex: String) -> Color {
        luminance(ofHex: hex) > 0.45 ? .black : .white
    }
}

/// Predefined paper-tone palette offered in the note colour picker.
enum NotePalette {
    static let presets: [String] = [
        "#FFF4B8", // yellow
        "#FFD9A8", // orange
        "#FFC9D6", // pink
        "#E4C9FF", // purple
        "#C9E4FF", // blue
        "#C9F0C9", // green
        "#F0F0F0", // light grey
        "#2B2B33"  // dark
    ]
}
