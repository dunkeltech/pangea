// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Jan Gehring
//
// This file is part of Pangea. See the LICENSE file for details.

import XCTest
@testable import Pangea

final class MarkdownParserTests: XCTestCase {
    func testHeading() {
        XCTAssertEqual(MarkdownParser.blocks(from: "## Ergebnis"), [.heading(level: 2, text: "Ergebnis")])
        // '#tag' is not a heading (no space).
        XCTAssertEqual(MarkdownParser.blocks(from: "#tag"), [.paragraph("#tag")])
    }

    func testTable() {
        let md = """
        | Repo | Status |
        |---|---|
        | `OCA/connector` | ✅ **Gemerged** |
        | `OCA/storage` | ❌ Offen |
        """
        let blocks = MarkdownParser.blocks(from: md)
        XCTAssertEqual(blocks, [
            .table(
                header: ["Repo", "Status"],
                rows: [["`OCA/connector`", "✅ **Gemerged**"], ["`OCA/storage`", "❌ Offen"]]
            )
        ])
    }

    func testTableWithSmartDashDelimiter() {
        // macOS smart-dashes can turn "---" into "—"; the parser must cope.
        let md = "| A | B |\n|—|—|\n| 1 | 2 |"
        XCTAssertEqual(MarkdownParser.blocks(from: md),
                       [.table(header: ["A", "B"], rows: [["1", "2"]])])
    }

    func testBulletAndOrderedLists() {
        XCTAssertEqual(MarkdownParser.blocks(from: "- eins\n- zwei"), [.bulletList(["eins", "zwei"])])
        XCTAssertEqual(MarkdownParser.blocks(from: "1. eins\n2. zwei"), [.orderedList(["eins", "zwei"])])
    }

    func testHorizontalRuleAndParagraph() {
        let blocks = MarkdownParser.blocks(from: "Text hier\n\n---\n\nMehr Text")
        XCTAssertEqual(blocks, [.paragraph("Text hier"), .horizontalRule, .paragraph("Mehr Text")])
    }

    func testCodeBlock() {
        let md = "```\ncurl https://x\n```"
        XCTAssertEqual(MarkdownParser.blocks(from: md), [.codeBlock("curl https://x")])
    }

    func testMixedDocument() {
        let md = """
        ## Titel

        | A | B |
        |---|---|
        | 1 | 2 |

        **Zusammenfassung:** fertig
        """
        let blocks = MarkdownParser.blocks(from: md)
        XCTAssertEqual(blocks.first, .heading(level: 2, text: "Titel"))
        XCTAssertEqual(blocks.count, 3)
        if case .table = blocks[1] {} else { XCTFail("expected table as second block") }
        XCTAssertEqual(blocks.last, .paragraph("**Zusammenfassung:** fertig"))
    }
}
