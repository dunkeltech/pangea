// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Jan Gehring
//
// This file is part of Pangea. See the LICENSE file for details.

import Foundation
import SwiftData

/// A single sticky note. Persisted via SwiftData; each note is shown in its own
/// borderless desktop window (see `NoteWindowManager`).
@Model
final class Note {
    /// Stable identity used to map a note to its on-screen window.
    var id: UUID
    var content: String
    /// Background colour as a hex string, e.g. `#FFF4B8`.
    var colorHex: String

    // Window frame (bottom-left origin, AppKit screen coordinates).
    var positionX: Double
    var positionY: Double
    var width: Double
    var height: Double

    var isPinned: Bool
    /// Hidden ("closed") notes stay in the store but their window isn't shown.
    var isHidden: Bool = false
    var groupID: UUID?

    /// Note type: `"text"` (default) or `"whiteboard"`. See `NoteKind`.
    var kind: String = NoteKind.text.rawValue
    /// Optional user-assigned name (used for whiteboards).
    var title: String = ""
    /// Serialised `Diagram` for whiteboard notes; `nil` for text notes.
    var diagramData: Data?

    /// Rich-text content as RTF. `content` mirrors the plain text for search/AI.
    var rtfData: Data?

    // AI / RAG (populated from M4 onwards).
    var embedding: Data?
    var embeddingModel: String?
    /// Hash of the content that produced `embedding`, to skip redundant requests.
    var embeddingHash: String?

    var createdAt: Date
    var updatedAt: Date

    init(
        content: String = "",
        colorHex: String = Note.defaultColorHex,
        positionX: Double,
        positionY: Double,
        width: Double = Note.defaultSize.width,
        height: Double = Note.defaultSize.height,
        kind: NoteKind = .text
    ) {
        self.id = UUID()
        self.content = content
        self.colorHex = colorHex
        self.positionX = positionX
        self.positionY = positionY
        self.width = width
        self.height = height
        self.isPinned = false
        self.isHidden = false
        self.groupID = nil
        self.kind = kind.rawValue
        self.title = ""
        self.diagramData = nil
        self.rtfData = nil
        self.embedding = nil
        self.embeddingModel = nil
        self.embeddingHash = nil
        let now = Date()
        self.createdAt = now
        self.updatedAt = now
    }

    /// Typed accessor for `kind`.
    var noteKind: NoteKind { NoteKind(rawValue: kind) ?? .text }

    /// Trimmed non-empty `title`, or `nil` when unnamed.
    var whiteboardTitle: String? {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    static let defaultColorHex = "#FFF4B8"
    static let defaultSize = CGSize(width: 260, height: 260)
    static let defaultWhiteboardSize = CGSize(width: 560, height: 420)
}
