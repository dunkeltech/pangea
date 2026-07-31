// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Jan Gehring
//
// This file is part of Pangea. See the LICENSE file for details.

import XCTest
@testable import Pangea

final class GoogleDocRefTests: XCTestCase {
    func testParsesDocument() {
        let ref = GoogleDocRef.parse("https://docs.google.com/document/d/ABC123/edit?usp=sharing")
        XCTAssertEqual(ref?.id, "ABC123")
        XCTAssertEqual(ref?.kind, .document)
        XCTAssertEqual(ref?.kind.exportMime, "text/plain")
    }

    func testParsesSpreadsheet() {
        let ref = GoogleDocRef.parse("https://docs.google.com/spreadsheets/d/XYZ-9/edit#gid=0")
        XCTAssertEqual(ref?.id, "XYZ-9")
        XCTAssertEqual(ref?.kind, .spreadsheet)
        XCTAssertEqual(ref?.kind.exportMime, "text/csv")
    }

    func testParsesPresentation() {
        XCTAssertEqual(GoogleDocRef.parse("https://docs.google.com/presentation/d/PPP/edit")?.kind, .presentation)
    }

    func testPreviewURL() {
        let ref = GoogleDocRef.parse("https://docs.google.com/document/d/ABC/edit")
        XCTAssertEqual(ref?.previewURL?.absoluteString, "https://docs.google.com/document/d/ABC/preview")
    }

    func testRejectsNonGoogleOrMalformed() {
        XCTAssertNil(GoogleDocRef.parse("https://example.com/document/d/ABC/edit"))
        XCTAssertNil(GoogleDocRef.parse("https://docs.google.com/document/ABC"))
        XCTAssertNil(GoogleDocRef.parse("   "))
    }
}
