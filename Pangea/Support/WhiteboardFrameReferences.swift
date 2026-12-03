// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Jan Gehring
//
// This file is part of Pangea. See the LICENSE file for details.

import CoreGraphics
import Foundation

/// Identifies a specific frame inside a specific source whiteboard.
struct FrameSliceKey: Hashable, Sendable {
    var sourceWhiteboardID: UUID
    var sourceFrameID: UUID
}

/// Self-contained snapshot of a frame, its direct child nodes, and internal edges.
struct FrameSlice: Equatable, Sendable {
    var frame: DiagramNode?
    var children: [DiagramNode]
    var internalEdges: [DiagramEdge]
}

/// Metadata for a resolved frame reference in a host whiteboard's displayed diagram.
struct ResolvedFrameReference: Equatable, Sendable {
    var reference: DiagramFrameReference
    var sourceWhiteboardTitle: String
    var sourceFrameOrigin: CGPoint
    var memberNodeIDs: Set<UUID>
    var internalEdgeIDs: Set<UUID>
}

/// Fast lookup index mapping resolved node/edge IDs back to their referenced frame.
struct FrameReferenceIndex: Equatable, Sendable {
    var byFrameID: [UUID: ResolvedFrameReference] = [:]
    var ownerFrameByNodeID: [UUID: UUID] = [:]
    var ownerFrameByEdgeID: [UUID: UUID] = [:]

    func isReferencedFrame(_ id: UUID) -> Bool {
        byFrameID[id] != nil
    }

    func isReferencedNode(_ id: UUID) -> Bool {
        ownerFrameByNodeID[id] != nil
    }

    func reference(forFrame id: UUID) -> ResolvedFrameReference? {
        byFrameID[id]
    }

    func reference(forNode id: UUID) -> ResolvedFrameReference? {
        guard let frameID = ownerFrameByNodeID[id] else { return nil }
        return byFrameID[frameID]
    }

    func reference(forEdge id: UUID) -> ResolvedFrameReference? {
        guard let frameID = ownerFrameByEdgeID[id] else { return nil }
        return byFrameID[frameID]
    }
}

/// Result of resolving a local `Diagram` (including its `frameReferences`) against
/// source whiteboards.
struct ResolvedDiagramResult: Equatable, Sendable {
    var diagram: Diagram
    var index: FrameReferenceIndex
    var validReferences: [DiagramFrameReference]
}

/// Result of splitting a displayed diagram back into the host whiteboard's local
/// diagram and any updated source whiteboard diagrams.
struct DiagramSplitResult: Equatable, Sendable {
    var localDiagram: Diagram
    var sourceUpdates: [UUID: Diagram]
}

/// One frame entry in the "Link Frame" picker sheet.
struct WhiteboardFrameCatalogItem: Identifiable, Equatable, Sendable {
    var id: UUID
    var title: String
    var colorHex: String
    var childCount: Int
    var isAlreadyReferenced: Bool
}

/// A source whiteboard with its linkable local frames.
struct WhiteboardFrameCatalogGroup: Identifiable, Equatable, Sendable {
    var id: UUID
    var title: String
    var frames: [WhiteboardFrameCatalogItem]
}

/// Pure, UI-free resolution, write-back reconciliation, and detachment logic for
/// cross-whiteboard frame references.
enum WhiteboardFrameReferences {
    private static let coordinateSnapEpsilon: Double = 1e-6

    /// Extracts a frame, all recursive descendant nodes (including nested sub-frames
    /// and their children), and all edges whose endpoints both lie inside that subtree.
    static func extractSlice(from diagram: Diagram, frameID: UUID) -> FrameSlice {
        let frame = diagram.nodes.first { $0.id == frameID && $0.isFrame }
        let descendantIDs: Set<UUID> = frame != nil ? diagram.frameDescendants(of: frameID) : []
        let children = diagram.nodes.filter { descendantIDs.contains($0.id) }
        var memberIDs = descendantIDs
        if let frame {
            memberIDs.insert(frame.id)
        }
        let internalEdges = diagram.edges.filter {
            memberIDs.contains($0.from) && memberIDs.contains($0.to)
        }
        return FrameSlice(frame: frame, children: children, internalEdges: internalEdges)
    }

    /// Applies an updated `FrameSlice` back into `sourceDiagram`, leaving all
    /// unrelated frames, nodes, external edges, and `frameReferences` intact.
    static func applySlice(_ slice: FrameSlice, to sourceDiagram: Diagram, frameID: UUID) -> Diagram {
        let oldSlice = extractSlice(from: sourceDiagram, frameID: frameID)
        let preservedParentFrameID = oldSlice.frame?.frameID
        var oldMemberIDs = Set(oldSlice.children.map(\.id))
        if let oldFrame = oldSlice.frame {
            oldMemberIDs.insert(oldFrame.id)
        }
        let oldInternalEdgeIDs = Set(oldSlice.internalEdges.map(\.id))

        var newMemberIDs = Set(slice.children.map(\.id))
        if let newFrame = slice.frame {
            newMemberIDs.insert(newFrame.id)
        }

        let resolvedParentFrameID: UUID? = {
            guard let parentID = preservedParentFrameID, !newMemberIDs.contains(parentID) else {
                return nil
            }
            return parentID
        }()

        let oldFrameIndex = sourceDiagram.nodes.firstIndex { $0.id == frameID && $0.isFrame }
        var newNodes: [DiagramNode] = []
        newNodes.reserveCapacity(sourceDiagram.nodes.count + slice.children.count)

        var insertedFrame = false
        for (idx, node) in sourceDiagram.nodes.enumerated() {
            if idx == oldFrameIndex {
                if let newFrame = slice.frame {
                    var normalizedFrame = newFrame
                    normalizedFrame.frameID = resolvedParentFrameID
                    newNodes.append(normalizedFrame)
                }
                insertedFrame = true
                continue
            }
            if oldMemberIDs.contains(node.id) || newMemberIDs.contains(node.id) {
                continue
            }
            newNodes.append(node)
        }

        if !insertedFrame, let newFrame = slice.frame {
            var normalizedFrame = newFrame
            normalizedFrame.frameID = resolvedParentFrameID
            newNodes.append(normalizedFrame)
        }

        let sliceFrameIDs = Set(slice.children.filter(\.isFrame).map(\.id)).union([frameID])
        for var child in slice.children {
            if let fid = child.frameID, sliceFrameIDs.contains(fid), fid != child.id {
                child.frameID = fid
            } else {
                child.frameID = frameID
            }
            newNodes.append(child)
        }

        let remainingNodeIDs = Set(newNodes.map(\.id))
        let newInternalEdgeIDs = Set(slice.internalEdges.map(\.id))

        var newEdges = sourceDiagram.edges.filter { edge in
            if oldInternalEdgeIDs.contains(edge.id) || newInternalEdgeIDs.contains(edge.id) {
                return false
            }
            return remainingNodeIDs.contains(edge.from) && remainingNodeIDs.contains(edge.to)
        }
        for edge in slice.internalEdges where remainingNodeIDs.contains(edge.from) && remainingNodeIDs.contains(edge.to) {
            newEdges.append(edge)
        }

        return Diagram(
            nodes: newNodes,
            edges: newEdges,
            frameReferences: sourceDiagram.frameReferences
        )
    }

    /// Resolves a whiteboard's local diagram and `frameReferences` into a combined
    /// display diagram plus a `FrameReferenceIndex`.
    static func resolve(
        local: Diagram,
        hostWhiteboardID: UUID,
        lookupSource: (UUID) -> (title: String?, diagram: Diagram)?
    ) -> ResolvedDiagramResult {
        var resolvedNodes = local.nodes
        var resolvedEdges = local.edges
        var index = FrameReferenceIndex()
        var validReferences: [DiagramFrameReference] = []

        var seenKeys: Set<FrameSliceKey> = []
        var seenNodeIDs = Set(local.nodes.map(\.id))
        var seenEdgeIDs = Set(local.edges.map(\.id))
        let localFrameIDs = Set(local.nodes.filter(\.isFrame).map(\.id))

        for ref in local.frameReferences {
            guard ref.sourceWhiteboardID != hostWhiteboardID else { continue }
            let key = FrameSliceKey(sourceWhiteboardID: ref.sourceWhiteboardID, sourceFrameID: ref.sourceFrameID)
            guard !seenKeys.contains(key) else { continue }
            guard let source = lookupSource(ref.sourceWhiteboardID) else { continue }

            let slice = extractSlice(from: source.diagram, frameID: ref.sourceFrameID)
            guard let sourceFrame = slice.frame else { continue }
            guard !seenNodeIDs.contains(sourceFrame.id) else { continue }

            seenKeys.insert(key)
            validReferences.append(ref)

            let dx = ref.x - sourceFrame.x
            let dy = ref.y - sourceFrame.y

            var shiftedFrame = sourceFrame
            shiftedFrame.x = ref.x
            shiftedFrame.y = ref.y
            shiftedFrame.frameID = ref.frameID.flatMap { localFrameIDs.contains($0) ? $0 : nil }
            resolvedNodes.append(shiftedFrame)
            seenNodeIDs.insert(shiftedFrame.id)

            let sliceFrameIDs = Set(slice.children.filter(\.isFrame).map(\.id)).union([sourceFrame.id])
            var memberNodeIDs: Set<UUID> = [shiftedFrame.id]
            for child in slice.children {
                guard !seenNodeIDs.contains(child.id) else { continue }
                var shiftedChild = child
                shiftedChild.x += dx
                shiftedChild.y += dy
                if let fid = child.frameID, sliceFrameIDs.contains(fid), fid != child.id {
                    shiftedChild.frameID = fid
                } else {
                    shiftedChild.frameID = shiftedFrame.id
                }
                resolvedNodes.append(shiftedChild)
                seenNodeIDs.insert(shiftedChild.id)
                memberNodeIDs.insert(shiftedChild.id)
            }

            var internalEdgeIDs: Set<UUID> = []
            for edge in slice.internalEdges {
                guard !seenEdgeIDs.contains(edge.id),
                      memberNodeIDs.contains(edge.from),
                      memberNodeIDs.contains(edge.to) else { continue }
                resolvedEdges.append(edge)
                seenEdgeIDs.insert(edge.id)
                internalEdgeIDs.insert(edge.id)
            }

            let resolvedRef = ResolvedFrameReference(
                reference: ref,
                sourceWhiteboardTitle: displayTitle(source.title),
                sourceFrameOrigin: CGPoint(x: sourceFrame.x, y: sourceFrame.y),
                memberNodeIDs: memberNodeIDs,
                internalEdgeIDs: internalEdgeIDs
            )
            index.byFrameID[shiftedFrame.id] = resolvedRef
            for nodeID in memberNodeIDs {
                index.ownerFrameByNodeID[nodeID] = shiftedFrame.id
            }
            for edgeID in internalEdgeIDs {
                index.ownerFrameByEdgeID[edgeID] = shiftedFrame.id
            }
        }

        return ResolvedDiagramResult(
            diagram: Diagram(nodes: resolvedNodes, edges: resolvedEdges),
            index: index,
            validReferences: validReferences
        )
    }

    /// Reconciles edits on a resolved `displayed` diagram back into the host board's
    /// local diagram and any changed source whiteboards.
    static func split(
        displayed: Diagram,
        localReferences: [DiagramFrameReference],
        sourceDiagrams: [UUID: Diagram]
    ) -> DiagramSplitResult {
        var workingSources = sourceDiagrams
        var sourceUpdates: [UUID: Diagram] = [:]
        var updatedRefs: [DiagramFrameReference] = []
        var claimedNodeIDs: Set<UUID> = []
        var claimedEdgeIDs: Set<UUID> = []

        let rootRefFrameIDs = Set(localReferences.map(\.sourceFrameID))
        var childrenByParent: [UUID: [UUID]] = [:]
        for node in displayed.nodes {
            if let parentID = node.frameID {
                childrenByParent[parentID, default: []].append(node.id)
            }
        }

        func isOwnedByAnyReference(_ nodeID: UUID) -> Bool {
            if rootRefFrameIDs.contains(nodeID) { return true }
            return displayed.frameAncestors(of: nodeID).contains(where: rootRefFrameIDs.contains)
        }

        func collectDescendants(of rootFrameID: UUID) -> Set<UUID> {
            var descendants: Set<UUID> = []
            var visited: Set<UUID> = [rootFrameID]
            var queue: [UUID] = [rootFrameID]
            var idx = 0
            while idx < queue.count {
                let current = queue[idx]
                idx += 1
                for childID in childrenByParent[current] ?? [] where !visited.contains(childID) {
                    if rootRefFrameIDs.contains(childID) && childID != rootFrameID {
                        continue
                    }
                    visited.insert(childID)
                    descendants.insert(childID)
                    queue.append(childID)
                }
            }
            return descendants
        }

        for ref in localReferences {
            guard let currentSource = workingSources[ref.sourceWhiteboardID] else {
                updatedRefs.append(ref)
                continue
            }
            let oldSlice = extractSlice(from: currentSource, frameID: ref.sourceFrameID)
            guard let sourceFrame = oldSlice.frame else {
                continue
            }
            guard let displayedFrame = displayed.nodes.first(where: { $0.id == ref.sourceFrameID && $0.isFrame }) else {
                // Referenced frame was removed from the host board; drop only this reference.
                continue
            }

            var nextRef = ref
            nextRef.x = displayedFrame.x
            nextRef.y = displayedFrame.y
            if let parentID = displayedFrame.frameID,
               displayed.node(parentID)?.isFrame == true,
               !isOwnedByAnyReference(parentID) {
                nextRef.frameID = parentID
            } else {
                nextRef.frameID = nil
            }
            updatedRefs.append(nextRef)

            let dx = displayedFrame.x - sourceFrame.x
            let dy = displayedFrame.y - sourceFrame.y

            var updatedFrame = displayedFrame
            updatedFrame.x = sourceFrame.x
            updatedFrame.y = sourceFrame.y
            updatedFrame.frameID = sourceFrame.frameID

            let oldChildrenByID = Dictionary(uniqueKeysWithValues: oldSlice.children.map { ($0.id, $0) })
            let descendantIDs = collectDescendants(of: ref.sourceFrameID)
            let displayedChildren = displayed.nodes.filter { descendantIDs.contains($0.id) }

            var memberIDs = descendantIDs
            memberIDs.insert(ref.sourceFrameID)
            claimedNodeIDs.formUnion(memberIDs)

            let unshiftedChildren: [DiagramNode] = displayedChildren.map { child in
                var unshifted = child
                let rawX = child.x - dx
                let rawY = child.y - dy
                if let old = oldChildrenByID[child.id] {
                    unshifted.x = abs(rawX - old.x) < coordinateSnapEpsilon ? old.x : rawX
                    unshifted.y = abs(rawY - old.y) < coordinateSnapEpsilon ? old.y : rawY
                } else {
                    unshifted.x = rawX
                    unshifted.y = rawY
                }
                if let fid = child.frameID, memberIDs.contains(fid), fid != child.id {
                    unshifted.frameID = fid
                } else {
                    unshifted.frameID = ref.sourceFrameID
                }
                return unshifted
            }

            let newInternalEdges = displayed.edges.filter {
                memberIDs.contains($0.from) && memberIDs.contains($0.to)
            }
            claimedEdgeIDs.formUnion(newInternalEdges.map(\.id))

            let newSlice = FrameSlice(
                frame: updatedFrame,
                children: unshiftedChildren,
                internalEdges: newInternalEdges
            )
            if newSlice != oldSlice {
                let updatedSource = applySlice(newSlice, to: currentSource, frameID: ref.sourceFrameID)
                workingSources[ref.sourceWhiteboardID] = updatedSource
                sourceUpdates[ref.sourceWhiteboardID] = updatedSource
            }
        }

        let localNodes = displayed.nodes.filter { !claimedNodeIDs.contains($0.id) }
        let remainingNodeIDs = Set(displayed.nodes.map(\.id))
        let localEdges = displayed.edges.filter {
            !claimedEdgeIDs.contains($0.id)
                && remainingNodeIDs.contains($0.from)
                && remainingNodeIDs.contains($0.to)
        }

        return DiagramSplitResult(
            localDiagram: Diagram(
                nodes: localNodes,
                edges: localEdges,
                frameReferences: updatedRefs
            ),
            sourceUpdates: sourceUpdates
        )
    }

    /// Converts a referenced frame in `localDiagram` into a standalone local copy
    /// with fresh UUIDs, preserving its placement on the host board and remapping
    /// any local edges that pointed into or out of the referenced frame.
    static func detach(
        frameID: UUID,
        in localDiagram: Diagram,
        sourceDiagram: Diagram
    ) -> (diagram: Diagram, newFrameID: UUID)? {
        guard let refIndex = localDiagram.frameReferences.firstIndex(where: { $0.sourceFrameID == frameID }) else {
            return nil
        }
        let ref = localDiagram.frameReferences[refIndex]
        let slice = extractSlice(from: sourceDiagram, frameID: frameID)
        guard let sourceFrame = slice.frame else { return nil }

        let dx = ref.x - sourceFrame.x
        let dy = ref.y - sourceFrame.y

        let newFrameID = UUID()
        var idMap: [UUID: UUID] = [sourceFrame.id: newFrameID]
        for child in slice.children {
            idMap[child.id] = UUID()
        }

        var groupMap: [UUID: UUID] = [:]

        var copiedFrame = sourceFrame
        copiedFrame.id = newFrameID
        copiedFrame.x = ref.x
        copiedFrame.y = ref.y
        copiedFrame.frameID = ref.frameID
        copiedFrame.groupID = nil

        var copiedChildren: [DiagramNode] = []
        copiedChildren.reserveCapacity(slice.children.count)
        for child in slice.children {
            guard let mappedID = idMap[child.id] else { continue }
            var copy = child
            copy.id = mappedID
            copy.x += dx
            copy.y += dy
            copy.frameID = child.frameID.flatMap { idMap[$0] } ?? newFrameID
            if let gid = child.groupID {
                copy.groupID = groupMap[gid] ?? {
                    let mapped = UUID()
                    groupMap[gid] = mapped
                    return mapped
                }()
            }
            copiedChildren.append(copy)
        }

        var copiedEdges: [DiagramEdge] = []
        copiedEdges.reserveCapacity(slice.internalEdges.count)
        for edge in slice.internalEdges {
            guard let from = idMap[edge.from], let to = idMap[edge.to] else { continue }
            var copy = edge
            copy.id = UUID()
            copy.from = from
            copy.to = to
            copiedEdges.append(copy)
        }

        let remappedLocalEdges: [DiagramEdge] = localDiagram.edges.map { edge in
            var updated = edge
            if let mappedFrom = idMap[edge.from] { updated.from = mappedFrom }
            if let mappedTo = idMap[edge.to] { updated.to = mappedTo }
            return updated
        }

        var nextRefs = localDiagram.frameReferences
        nextRefs.remove(at: refIndex)

        var nextNodes = localDiagram.nodes
        nextNodes.append(copiedFrame)
        nextNodes.append(contentsOf: copiedChildren)

        var nextEdges = remappedLocalEdges
        nextEdges.append(contentsOf: copiedEdges)

        return (
            Diagram(nodes: nextNodes, edges: nextEdges, frameReferences: nextRefs),
            newFrameID
        )
    }

    /// Builds the grouped frame catalog for the Frame Reference Picker UI.
    static func availableFrames(
        in whiteboards: [(id: UUID, title: String?, diagram: Diagram)],
        excluding hostID: UUID,
        alreadyReferenced: Set<FrameSliceKey>
    ) -> [WhiteboardFrameCatalogGroup] {
        whiteboards.compactMap { wb in
            guard wb.id != hostID else { return nil }
            let frames = wb.diagram.orderedFrames
            guard !frames.isEmpty else { return nil }
            let items: [WhiteboardFrameCatalogItem] = frames.map { frame in
                let trimmed = frame.text.trimmingCharacters(in: .whitespacesAndNewlines)
                let title = trimmed.isEmpty ? String(localized: "Frame") : trimmed
                let slice = extractSlice(from: wb.diagram, frameID: frame.id)
                let childCount = slice.children.count
                let key = FrameSliceKey(sourceWhiteboardID: wb.id, sourceFrameID: frame.id)
                let ancestorReferenced = wb.diagram.frameAncestors(of: frame.id).contains { ancestorID in
                    alreadyReferenced.contains(FrameSliceKey(sourceWhiteboardID: wb.id, sourceFrameID: ancestorID))
                }
                let descendantReferenced = slice.children.contains { child in
                    child.isFrame && alreadyReferenced.contains(FrameSliceKey(sourceWhiteboardID: wb.id, sourceFrameID: child.id))
                }
                return WhiteboardFrameCatalogItem(
                    id: frame.id,
                    title: title,
                    colorHex: frame.colorHex,
                    childCount: childCount,
                    isAlreadyReferenced: alreadyReferenced.contains(key) || ancestorReferenced || descendantReferenced
                )
            }
            return WhiteboardFrameCatalogGroup(
                id: wb.id,
                title: displayTitle(wb.title),
                frames: items
            )
        }
    }

    private static func displayTitle(_ raw: String?) -> String {
        let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? String(localized: "Untitled whiteboard") : trimmed
    }
}
