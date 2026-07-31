// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Jan Gehring
//
// This file is part of Pangea. See the LICENSE file for details.

import XCTest
import SwiftUI
@testable import Pangea

final class ColorHexTests: XCTestCase {
    func testLuminanceOfKnownColors() {
        XCTAssertEqual(NoteColor.luminance(ofHex: "#FFFFFF"), 1.0, accuracy: 0.001)
        XCTAssertEqual(NoteColor.luminance(ofHex: "#000000"), 0.0, accuracy: 0.001)
    }

    func testTextColorContrast() {
        // Light paper yellow → black text; a dark colour → white text.
        XCTAssertEqual(NoteColor.textColor(forHex: Note.defaultColorHex), .black)
        XCTAssertEqual(NoteColor.textColor(forHex: "#1E1E28"), .white)
    }

    func testMalformedHexFallsBackToWhite() {
        let (r, g, b, a) = Color.rgba(fromHex: "not-a-color")
        XCTAssertEqual([r, g, b, a], [1, 1, 1, 1])
    }

    func testHexRoundTrip() {
        // toHex() feeds the custom ColorPicker binding; it must round-trip the palette.
        for hex in NotePalette.presets {
            XCTAssertEqual(Color(hex: hex).toHex(), hex, "round-trip failed for \(hex)")
        }
    }
}
