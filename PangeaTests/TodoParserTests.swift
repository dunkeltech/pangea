// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Jan Gehring
//
// This file is part of Pangea. See the LICENSE file for details.

import XCTest
@testable import Pangea

final class TodoParserTests: XCTestCase {
    func testCountsMixedBracketMarkers() {
        let text = """
        [ ] A
        [/] B
        normal line
        [x] C
        [ ] D
        """
        XCTAssertEqual(TodoParser.stats(in: text), TodoParser.Stats(done: 2, total: 4))
    }

    func testCountsGlyphMarkers() {
        let text = "☐ A\n☑ B\nplain\n☐ C"
        XCTAssertEqual(TodoParser.stats(in: text), TodoParser.Stats(done: 1, total: 3))
    }

    func testCountsMixedGlyphAndBracket() {
        XCTAssertEqual(TodoParser.stats(in: "☐ A\n[x] B"), TodoParser.Stats(done: 1, total: 2))
    }

    func testNoTodosReturnsNil() {
        XCTAssertNil(TodoParser.stats(in: "just some\ntext here"))
        XCTAssertNil(TodoParser.stats(in: ""))
    }

    func testIndentedMarkersCount() {
        XCTAssertEqual(TodoParser.stats(in: "  [ ] indented\n\t☑ tabbed"), TodoParser.Stats(done: 1, total: 2))
    }

    func testBracketMarkerHasLengthThree() {
        XCTAssertEqual(TodoParser.marker(inLine: "[ ] task"),
                       TodoParser.Marker(startOffset: 0, length: 3, isDone: false))
        XCTAssertEqual(TodoParser.marker(inLine: "  [/] task"),
                       TodoParser.Marker(startOffset: 2, length: 3, isDone: true))
    }

    func testGlyphMarkerHasLengthOne() {
        XCTAssertEqual(TodoParser.marker(inLine: "☐ task"),
                       TodoParser.Marker(startOffset: 0, length: 1, isDone: false))
        XCTAssertEqual(TodoParser.marker(inLine: "☑ task"),
                       TodoParser.Marker(startOffset: 0, length: 1, isDone: true))
    }

    func testInvalidMarkers() {
        XCTAssertNil(TodoParser.marker(inLine: "no marker"))
        XCTAssertNil(TodoParser.marker(inLine: "[z] invalid status"))
    }

    func testGlyphMapping() {
        XCTAssertEqual(TodoParser.glyph(forDone: false), "☐")
        XCTAssertEqual(TodoParser.glyph(forDone: true), "☑")
    }
}
