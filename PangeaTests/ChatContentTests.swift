// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Jan Gehring
//
// This file is part of Pangea. See the LICENSE file for details.

import XCTest
@testable import Pangea

final class ChatContentTests: XCTestCase {
    private func imageAttachment() -> ChatAttachment {
        ChatAttachment(kind: .image, filename: "a.png", mimeType: "image/png", data: Data([0x1, 0x2]))
    }
    private func pdfAttachment() -> ChatAttachment {
        ChatAttachment(kind: .pdf, filename: "doc.pdf", mimeType: "application/pdf", data: Data([0x3]))
    }

    func testPlainStringWhenNoAttachments() {
        let content = ChatContent.userContent(text: "Hallo", attachments: [])
        XCTAssertEqual(content as? String, "Hallo")
    }

    func testPartsArrayWithImage() {
        let content = ChatContent.userContent(text: "Describe the image", attachments: [imageAttachment()])
        let parts = content as? [[String: Any]]
        XCTAssertEqual(parts?.count, 2)
        XCTAssertEqual(parts?.first?["type"] as? String, "text")
        XCTAssertEqual(parts?.last?["type"] as? String, "image_url")
    }

    func testEmptyTextOmitsTextPart() {
        let content = ChatContent.userContent(text: "   ", attachments: [pdfAttachment()])
        let parts = content as? [[String: Any]]
        XCTAssertEqual(parts?.count, 1)
        XCTAssertEqual(parts?.first?["type"] as? String, "file")
    }

    func testImageContentPartIsDataURL() {
        let part = imageAttachment().contentPart()
        let imageURL = part["image_url"] as? [String: Any]
        XCTAssertTrue((imageURL?["url"] as? String)?.hasPrefix("data:image/png;base64,") ?? false)
    }

    func testPDFContentPart() {
        let part = pdfAttachment().contentPart()
        XCTAssertEqual(part["type"] as? String, "file")
        let file = part["file"] as? [String: Any]
        XCTAssertEqual(file?["filename"] as? String, "doc.pdf")
        XCTAssertTrue((file?["file_data"] as? String)?.hasPrefix("data:application/pdf;base64,") ?? false)
    }
}
