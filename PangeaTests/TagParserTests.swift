// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Jan Gehring
//
// This file is part of Pangea. See the LICENSE file for details.

import XCTest
@testable import Pangea

final class TagParserTests: XCTestCase {
    func testExtractsTags() {
        XCTAssertEqual(TagParser.tags(in: "Milch kaufen #einkauf #dringend"), ["einkauf", "dringend"])
    }

    func testTagAtStart() {
        XCTAssertEqual(TagParser.tags(in: "#todo etwas"), ["todo"])
    }

    func testRequiresWordBoundary() {
        // '#' inside a word is not a tag.
        XCTAssertEqual(TagParser.tags(in: "abc#def"), [])
    }

    func testLowercasedAndDeduplicated() {
        XCTAssertEqual(TagParser.tags(in: "#Work also #work and #WORK"), ["work"])
    }

    func testTagCharactersAndTermination() {
        XCTAssertEqual(TagParser.tags(in: "#a-b_c, rest"), ["a-b_c"])
        XCTAssertEqual(TagParser.tags(in: "lone # and ## none"), [])
    }

    func testUnicodeLetters() {
        XCTAssertEqual(TagParser.tags(in: "#Übung heute"), ["übung"])
    }

    func testAllTagsUnionSorted() {
        let a = Note(content: "#b #a text", positionX: 0, positionY: 0)
        let b = Note(content: "#c #a", positionX: 0, positionY: 0)
        XCTAssertEqual(TagParser.allTags(in: [a, b]), ["a", "b", "c"])
    }

    func testHasTag() {
        XCTAssertTrue(TagParser.hasTag("Urgent", in: "note #urgent here"))
        XCTAssertFalse(TagParser.hasTag("later", in: "note #urgent here"))
    }
}
