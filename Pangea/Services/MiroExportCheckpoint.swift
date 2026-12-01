// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Jan Gehring
//
// This file is part of Pangea. See the LICENSE file for details.

import Foundation
import CoreGraphics
import os

/// Which part of a whiteboard is being exported to Miro.
enum MiroExportScope: String, Codable, Sendable {
    case all
    case selection
}

/// Incremental state tracked during `MiroClient.exportDiagram` so an interrupted
/// export can resume without duplicating already-created Miro items.
struct MiroExportProgress: Codable, Equatable, Sendable {
    var offsetDX: Double
    var offsetDY: Double
    /// Maps Pangea `DiagramNode.id` → created Miro item ID.
    var nodeMap: [UUID: String]
    /// Pangea `DiagramEdge.id` values already created as Miro connectors.
    var edgeIDs: Set<UUID>
    /// Pangea `groupID` values already created as Miro groups.
    var groupIDs: Set<UUID>

    init(
        offset: CGVector,
        nodeMap: [UUID: String] = [:],
        edgeIDs: Set<UUID> = [],
        groupIDs: Set<UUID> = []
    ) {
        self.offsetDX = offset.dx
        self.offsetDY = offset.dy
        self.nodeMap = nodeMap
        self.edgeIDs = edgeIDs
        self.groupIDs = groupIDs
    }

    var offset: CGVector { CGVector(dx: offsetDX, dy: offsetDY) }
}

/// Persisted checkpoint for an interrupted Miro export of a specific whiteboard,
/// target board, and scope.
struct MiroExportCheckpoint: Codable, Equatable, Sendable {
    let noteID: UUID
    let boardID: String
    var boardRef: String
    let scope: MiroExportScope
    /// Node IDs included when `scope == .selection` (used to verify matching selection on resume).
    var selectedNodeIDs: [UUID]
    var progress: MiroExportProgress
    var totalNodes: Int
    var totalEdges: Int
    var updatedAt: Date

    /// Number of nodes from `diagram` already present in this checkpoint.
    func exportedNodeCount(in diagram: Diagram) -> Int {
        diagram.nodes.reduce(0) { $0 + (progress.nodeMap[$1.id] != nil ? 1 : 0) }
    }

    /// Number of edges from `diagram` already present in this checkpoint.
    func exportedEdgeCount(in diagram: Diagram) -> Int {
        diagram.edges.reduce(0) { $0 + (progress.edgeIDs.contains($1.id) ? 1 : 0) }
    }

    /// True if this checkpoint applies to the given diagram and scope.
    func matches(diagram: Diagram, scope: MiroExportScope) -> Bool {
        guard self.scope == scope else { return false }
        if scope == .selection {
            return Set(selectedNodeIDs) == Set(diagram.nodes.map(\.id))
                && (!progress.nodeMap.isEmpty || !progress.edgeIDs.isEmpty)
        }
        return !progress.nodeMap.isEmpty || !progress.edgeIDs.isEmpty
    }
}

/// Stores interrupted Miro export checkpoints in UserDefaults (per active profile).
final class MiroExportCheckpointStore: @unchecked Sendable {
    private static let storageKey = "miro.exportCheckpoints"
    private let defaultsProvider: @Sendable () -> UserDefaults
    private let lock = OSAllocatedUnfairLock()

    init(defaults: @escaping @Sendable () -> UserDefaults = { ProfileManager.activeDefaults }) {
        self.defaultsProvider = defaults
    }

    private func storageID(noteID: UUID, boardID: String, scope: MiroExportScope) -> String {
        "\(noteID.uuidString)|\(boardID)|\(scope.rawValue)"
    }

    func checkpoint(noteID: UUID, boardID: String, scope: MiroExportScope) -> MiroExportCheckpoint? {
        lock.withLock {
            loadAll()[storageID(noteID: noteID, boardID: boardID, scope: scope)]
        }
    }

    func checkpoints(for noteID: UUID, scope: MiroExportScope) -> [MiroExportCheckpoint] {
        lock.withLock {
            loadAll().values
                .filter { $0.noteID == noteID && $0.scope == scope }
                .sorted { $0.updatedAt > $1.updatedAt }
        }
    }

    func save(_ checkpoint: MiroExportCheckpoint) {
        lock.withLock {
            var all = loadAll()
            let key = storageID(noteID: checkpoint.noteID, boardID: checkpoint.boardID, scope: checkpoint.scope)
            all[key] = checkpoint
            persistAll(all)
        }
    }

    func clear(noteID: UUID, boardID: String, scope: MiroExportScope) {
        lock.withLock {
            var all = loadAll()
            let key = storageID(noteID: noteID, boardID: boardID, scope: scope)
            guard all.removeValue(forKey: key) != nil else { return }
            persistAll(all)
        }
    }

    private func loadAll() -> [String: MiroExportCheckpoint] {
        guard let data = defaultsProvider().data(forKey: Self.storageKey),
              let decoded = try? JSONDecoder().decode([String: MiroExportCheckpoint].self, from: data) else {
            return [:]
        }
        return decoded
    }

    private func persistAll(_ all: [String: MiroExportCheckpoint]) {
        if all.isEmpty {
            defaultsProvider().removeObject(forKey: Self.storageKey)
            return
        }
        guard let data = try? JSONEncoder().encode(all) else { return }
        defaultsProvider().set(data, forKey: Self.storageKey)
    }
}
