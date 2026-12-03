// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Jan Gehring
//
// This file is part of Pangea. See the LICENSE file for details.

import Foundation
import SwiftData

extension Notification.Name {
    static let whiteboardDidChange = Notification.Name("tech.dunkel.pangea.whiteboardDidChange")
    static let whiteboardFocusFrame = Notification.Name("tech.dunkel.pangea.whiteboardFocusFrame")
}

/// Minimal persistence abstraction for reading/saving whiteboards across
/// live-synced `WhiteboardModel` instances (backed by SwiftData in the app and
/// an in-memory store in unit tests).
@MainActor
protocol WhiteboardStore: AnyObject {
    func fetchWhiteboards() -> [Note]
    func fetchWhiteboard(id: UUID) -> Note?
    func save()
}

/// SwiftData-backed `WhiteboardStore` used by the running app.
@MainActor
final class SwiftDataWhiteboardStore: WhiteboardStore {
    let modelContext: ModelContext

    init(modelContext: ModelContext) {
        self.modelContext = modelContext
    }

    func fetchWhiteboards() -> [Note] {
        WhiteboardReferenceSync.fetchWhiteboards(in: modelContext)
    }

    func fetchWhiteboard(id: UUID) -> Note? {
        WhiteboardReferenceSync.fetchWhiteboard(id: id, in: modelContext)
    }

    func save() {
        try? modelContext.save()
    }
}

/// Coordinates cross-whiteboard live synchronization, frame-focus navigation,
/// and eager detachment of references when source frames or whiteboards are deleted.
@MainActor
enum WhiteboardReferenceSync {
    nonisolated private static let whiteboardIDKey = "whiteboardID"
    nonisolated private static let senderIDKey = "senderID"
    nonisolated private static let frameIDKey = "frameID"

    static func postDidChange(whiteboardID: UUID, senderID: UUID) {
        NotificationCenter.default.post(
            name: .whiteboardDidChange,
            object: nil,
            userInfo: [
                whiteboardIDKey: whiteboardID,
                senderIDKey: senderID,
            ]
        )
    }

    nonisolated static func parseDidChange(_ notification: Notification) -> (whiteboardID: UUID, senderID: UUID)? {
        guard let info = notification.userInfo,
              let whiteboardID = info[whiteboardIDKey] as? UUID,
              let senderID = info[senderIDKey] as? UUID else {
            return nil
        }
        return (whiteboardID, senderID)
    }

    static func postFocusFrame(whiteboardID: UUID, frameID: UUID) {
        NotificationCenter.default.post(
            name: .whiteboardFocusFrame,
            object: nil,
            userInfo: [
                whiteboardIDKey: whiteboardID,
                frameIDKey: frameID,
            ]
        )
    }

    nonisolated static func parseFocusFrame(_ notification: Notification) -> (whiteboardID: UUID, frameID: UUID)? {
        guard let info = notification.userInfo,
              let whiteboardID = info[whiteboardIDKey] as? UUID,
              let frameID = info[frameIDKey] as? UUID else {
            return nil
        }
        return (whiteboardID, frameID)
    }

    static func fetchWhiteboards(in context: ModelContext) -> [Note] {
        let whiteboardKind = NoteKind.whiteboard.rawValue
        let descriptor = FetchDescriptor<Note>(
            predicate: #Predicate { $0.kind == whiteboardKind },
            sortBy: [SortDescriptor(\.updatedAt, order: .reverse)]
        )
        return (try? context.fetch(descriptor)) ?? []
    }

    static func fetchWhiteboard(id: UUID, in context: ModelContext) -> Note? {
        let descriptor = FetchDescriptor<Note>(predicate: #Predicate { $0.id == id })
        return (try? context.fetch(descriptor))?.first
    }

    /// Resolves a whiteboard's local diagram + `frameReferences` using all source
    /// whiteboards in `context`.
    static func resolveDiagram(for note: Note, in context: ModelContext?) -> ResolvedDiagramResult {
        let local = DiagramStore.decode(note.diagramData)
        return resolveDiagram(local: local, hostWhiteboardID: note.id, in: context)
    }

    static func resolveDiagram(
        local: Diagram,
        hostWhiteboardID: UUID,
        in context: ModelContext?
    ) -> ResolvedDiagramResult {
        resolveDiagram(
            local: local,
            hostWhiteboardID: hostWhiteboardID,
            in: context.map(SwiftDataWhiteboardStore.init)
        )
    }

    static func resolveDiagram(
        local: Diagram,
        hostWhiteboardID: UUID,
        in store: (any WhiteboardStore)?
    ) -> ResolvedDiagramResult {
        guard let store else {
            return WhiteboardFrameReferences.resolve(
                local: local,
                hostWhiteboardID: hostWhiteboardID,
                lookupSource: { _ in nil }
            )
        }
        var cache: [UUID: (title: String?, diagram: Diagram)?] = [:]
        return WhiteboardFrameReferences.resolve(
            local: local,
            hostWhiteboardID: hostWhiteboardID,
            lookupSource: { sourceID in
                if let cached = cache[sourceID] {
                    return cached
                }
                guard let sourceNote = store.fetchWhiteboard(id: sourceID) else {
                    cache[sourceID] = Optional<(title: String?, diagram: Diagram)>.none
                    return nil
                }
                let entry: (title: String?, diagram: Diagram) = (
                    sourceNote.whiteboardTitle,
                    DiagramStore.decode(sourceNote.diagramData)
                )
                cache[sourceID] = entry
                return entry
            }
        )
    }

    /// Converts all references pointing to `sourceID` (filtered to `frameIDs` when
    /// non-nil, or all frames of `sourceID` when nil) into standalone local copies
    /// on every other whiteboard in `context`. Must be called BEFORE deleting the
    /// source frames or source whiteboard.
    static func detachReferences(
        toSourceWhiteboard sourceID: UUID,
        frameIDs: Set<UUID>?,
        sourceDiagramOverride: Diagram? = nil,
        in context: ModelContext,
        senderID: UUID
    ) {
        detachReferences(
            toSourceWhiteboard: sourceID,
            frameIDs: frameIDs,
            sourceDiagramOverride: sourceDiagramOverride,
            in: SwiftDataWhiteboardStore(modelContext: context),
            senderID: senderID
        )
    }

    static func detachReferences(
        toSourceWhiteboard sourceID: UUID,
        frameIDs: Set<UUID>?,
        sourceDiagramOverride: Diagram? = nil,
        in store: any WhiteboardStore,
        senderID: UUID
    ) {
        let sourceDiagram: Diagram
        if let sourceDiagramOverride {
            sourceDiagram = sourceDiagramOverride
        } else if let sourceNote = store.fetchWhiteboard(id: sourceID) {
            sourceDiagram = DiagramStore.decode(sourceNote.diagramData)
        } else {
            return
        }

        let allWhiteboards = store.fetchWhiteboards()
        var modifiedWhiteboardIDs: [UUID] = []

        for otherNote in allWhiteboards where otherNote.id != sourceID {
            var otherLocal = DiagramStore.decode(otherNote.diagramData)
            let matchingRefs = otherLocal.frameReferences.filter { ref in
                ref.sourceWhiteboardID == sourceID
                    && (frameIDs == nil || frameIDs?.contains(ref.sourceFrameID) == true)
            }
            guard !matchingRefs.isEmpty else { continue }

            var didDetachAny = false
            for ref in matchingRefs {
                if let detached = WhiteboardFrameReferences.detach(
                    frameID: ref.sourceFrameID,
                    in: otherLocal,
                    sourceDiagram: sourceDiagram
                ) {
                    otherLocal = detached.diagram
                    didDetachAny = true
                }
            }
            guard didDetachAny else { continue }

            otherNote.diagramData = DiagramStore.encode(otherLocal)
            let resolved = resolveDiagram(local: otherLocal, hostWhiteboardID: otherNote.id, in: store)
            syncContentSummary(for: otherNote, resolvedDiagram: resolved.diagram)
            otherNote.updatedAt = Date()
            modifiedWhiteboardIDs.append(otherNote.id)
        }

        guard !modifiedWhiteboardIDs.isEmpty else { return }
        store.save()
        for id in modifiedWhiteboardIDs {
            postDidChange(whiteboardID: id, senderID: senderID)
        }
    }

    /// Updates `note.content` to match the resolved diagram summary when it changed.
    /// Returns `true` if `note.content` changed.
    @discardableResult
    static func syncContentSummary(for note: Note, resolvedDiagram: Diagram) -> Bool {
        let summary = DiagramText.describe(resolvedDiagram, title: note.whiteboardTitle)
        guard note.content != summary else { return false }
        note.content = summary
        return true
    }
}
