// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Jan Gehring
//
// This file is part of Pangea. See the LICENSE file for details.

import SwiftUI
import SwiftData
import AppKit
import UniformTypeIdentifiers
import WebKit


/// An in-progress connection being dragged from a node's handle.
struct DraftConnection {
    var from: UUID
    var current: CGPoint // document coordinates
}

/// A smart-alignment guide line shown while dragging (document coordinates).
struct AlignmentGuide: Equatable {
    enum Axis { case vertical, horizontal }
    var axis: Axis
    var position: CGFloat  // x for vertical, y for horizontal
    var start: CGFloat     // span start along the perpendicular axis
    var end: CGFloat       // span end
}

/// Pure snap computation: aligns a moving rectangle's edges/centres to nearby
/// static rectangles, returning the offset to apply and the guides to draw.
enum AlignmentSnapping {
    /// - Parameters:
    ///   - moving: the dragged group's bounding rect at the raw position.
    ///   - statics: candidate rects to align against.
    ///   - threshold: max distance (document units) that still snaps.
    static func snap(moving: CGRect, statics: [CGRect], threshold: CGFloat) -> (offset: CGSize, guides: [AlignmentGuide]) {
        guard !statics.isEmpty else { return (.zero, []) }
        let movingXs = [moving.minX, moving.midX, moving.maxX]
        let movingYs = [moving.minY, moving.midY, moving.maxY]

        var bestDX: CGFloat?
        var bestDY: CGFloat?
        var guideX: CGFloat?
        var guideY: CGFloat?

        for rect in statics {
            for sx in [rect.minX, rect.midX, rect.maxX] {
                for mx in movingXs where abs(sx - mx) <= threshold {
                    let d = sx - mx
                    if bestDX == nil || abs(d) < abs(bestDX!) { bestDX = d; guideX = sx }
                }
            }
            for sy in [rect.minY, rect.midY, rect.maxY] {
                for my in movingYs where abs(sy - my) <= threshold {
                    let d = sy - my
                    if bestDY == nil || abs(d) < abs(bestDY!) { bestDY = d; guideY = sy }
                }
            }
        }

        let offset = CGSize(width: bestDX ?? 0, height: bestDY ?? 0)
        let snapped = moving.offsetBy(dx: offset.width, dy: offset.height)

        var guides: [AlignmentGuide] = []
        if let gx = guideX {
            var lo = snapped.minY, hi = snapped.maxY
            for rect in statics where [rect.minX, rect.midX, rect.maxX].contains(where: { abs($0 - gx) < 0.5 }) {
                lo = min(lo, rect.minY); hi = max(hi, rect.maxY)
            }
            guides.append(AlignmentGuide(axis: .vertical, position: gx, start: lo, end: hi))
        }
        if let gy = guideY {
            var lo = snapped.minX, hi = snapped.maxX
            for rect in statics where [rect.minY, rect.midY, rect.maxY].contains(where: { abs($0 - gy) < 0.5 }) {
                lo = min(lo, rect.minX); hi = max(hi, rect.maxX)
            }
            guides.append(AlignmentGuide(axis: .horizontal, position: gy, start: lo, end: hi))
        }
        return (offset, guides)
    }
}

/// Snapshot of the whiteboard state captured for undo/redo.
struct WhiteboardSnapshot: Equatable {
    var localDiagram: Diagram
    var frameSlices: [FrameSliceKey: FrameSlice]
    var selectedNodes: Set<UUID>
    var selectedEdges: Set<UUID>
}

/// Holds all mutable whiteboard state. Zoom and pan are owned by an AppKit
/// `NSScrollView` (magnification + scrolling); this model just mirrors the
/// current magnification and visible rect for the toolbar and minimap. All node
/// and edge coordinates are in unscaled *document* space.
@MainActor
final class WhiteboardModel: ObservableObject, WhiteboardUndoHandling {
    @Published var diagram: Diagram
    @Published private(set) var referenceIndex = FrameReferenceIndex()
    @Published var selectedNodes: Set<UUID> = []
    @Published var selectedEdges: Set<UUID> = []
    /// Rubber-band selection rectangle (document coords) while shift-dragging.
    @Published var marquee: CGRect?
    /// Smart-alignment guides shown during a drag.
    @Published var guides: [AlignmentGuide] = []
    @Published var editingNodeID: UUID?
    /// Embed node currently receiving mouse/scroll events (WebView interaction).
    @Published var interactingNodeID: UUID?
    @Published var draft: DraftConnection?
    /// Sticky note colour remembered from the first `n` hotkey or toolbar pick.
    @Published var rememberedStickyColorHex: String?
    /// True after pressing `n` while waiting for a canvas click to place the sticky note.
    @Published var isPlacingStickyNote = false
    /// Triggered when `n` is pressed before any sticky note colour has been chosen.
    @Published var pendingStickyColorSelection = false
    /// Mirrored from the scroll view for the "%" label and minimap.
    @Published var magnification: CGFloat = 1
    @Published var visibleRect: CGRect = .zero
    @Published private(set) var canUndo = false
    @Published private(set) var canRedo = false

    /// Minimum canvas size; the document grows beyond this to always contain the
    /// content (plus a margin) so nothing gets clipped when dragged outward.
    static let minDocumentSize = CGSize(width: 4000, height: 4000)
    private static let documentMargin: CGFloat = 600

    /// The document (canvas) size — expands on the right/bottom to fit all nodes.
    var documentSize: CGSize {
        var width = Self.minDocumentSize.width
        var height = Self.minDocumentSize.height
        for node in diagram.nodes {
            width = max(width, node.frame.maxX + Self.documentMargin)
            height = max(height, node.frame.maxY + Self.documentMargin)
        }
        return CGSize(width: width, height: height)
    }
    weak var scrollView: NSScrollView?
    weak var canvasView: NSView?

    /// While the user drags/edits, don't clobber local state with a model reload.
    var isInteracting = false

    let instanceID = UUID()
    var noteID: UUID { note.id }

    private let note: Note
    private var localDiagram: Diagram
    private var pendingReload = false
    nonisolated(unsafe) private var notificationObservers: [NSObjectProtocol] = []

    var whiteboardStore: (any WhiteboardStore)? {
        didSet {
            if whiteboardStore != nil {
                reloadFromModel()
            }
        }
    }

    var modelContext: ModelContext? {
        didSet {
            whiteboardStore = modelContext.map(SwiftDataWhiteboardStore.init)
        }
    }
    /// Called after `persist()` when the diagram's textual summary changed, so
    /// the note can be re-embedded for search/RAG.
    var onContentChanged: (() -> Void)?
    private var dragOrigins: [UUID: CGPoint] = [:]
    private var resizeOrigins: [UUID: CGSize] = [:]
    private var edgeCurveOrigins: [UUID: CGVector] = [:]

    static let maxHistory = 100
    private var undoStack: [WhiteboardSnapshot] = []
    private var redoStack: [WhiteboardSnapshot] = []
    private var dragBeforeSnapshot: WhiteboardSnapshot?
    private var resizeBeforeSnapshot: WhiteboardSnapshot?
    private var edgeCurveBeforeSnapshot: WhiteboardSnapshot?
    private var editBeforeSnapshot: WhiteboardSnapshot?
    private var colorBeforeSnapshot: WhiteboardSnapshot?

    static let minMagnification: CGFloat = 0.25
    static let maxMagnification: CGFloat = 4.0

    init(note: Note) {
        self.note = note
        let decoded = DiagramStore.decode(note.diagramData)
        self.localDiagram = decoded
        self.diagram = decoded
        observeNotifications()
    }

    deinit {
        for observer in notificationObservers {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    private func observeNotifications() {
        let center = NotificationCenter.default
        let changeObserver = center.addObserver(forName: .whiteboardDidChange, object: nil, queue: nil) { [weak self] notification in
            guard let info = WhiteboardReferenceSync.parseDidChange(notification) else { return }
            if Thread.isMainThread {
                MainActor.assumeIsolated {
                    self?.handleExternalWhiteboardChange(whiteboardID: info.whiteboardID, senderID: info.senderID)
                }
            } else {
                Task { @MainActor [weak self] in
                    self?.handleExternalWhiteboardChange(whiteboardID: info.whiteboardID, senderID: info.senderID)
                }
            }
        }
        let focusObserver = center.addObserver(forName: .whiteboardFocusFrame, object: nil, queue: nil) { [weak self] notification in
            guard let info = WhiteboardReferenceSync.parseFocusFrame(notification) else { return }
            if Thread.isMainThread {
                MainActor.assumeIsolated {
                    self?.handleFocusFrame(whiteboardID: info.whiteboardID, frameID: info.frameID)
                }
            } else {
                Task { @MainActor [weak self] in
                    self?.handleFocusFrame(whiteboardID: info.whiteboardID, frameID: info.frameID)
                }
            }
        }
        notificationObservers = [changeObserver, focusObserver]
    }

    private func handleExternalWhiteboardChange(whiteboardID: UUID, senderID: UUID) {
        guard senderID != instanceID else { return }
        let affectsSelf = whiteboardID == note.id
            || localDiagram.frameReferences.contains { $0.sourceWhiteboardID == whiteboardID }
        guard affectsSelf else { return }
        if isInteracting || editingNodeID != nil {
            pendingReload = true
        } else {
            reloadFromModel()
        }
    }

    private func flushPendingReloadIfNeeded() {
        guard pendingReload, !isInteracting, editingNodeID == nil else { return }
        pendingReload = false
        reloadFromModel()
    }

    private func handleFocusFrame(whiteboardID: UUID, frameID: UUID) {
        guard whiteboardID == note.id else { return }
        reloadFromModel()
        guard let node = diagram.node(frameID) else { return }
        selectOnly(node: frameID)
        focusCanvasIfKey()
        guard let sv = scrollView else { return }
        let visible = sv.documentVisibleRect
        if !visible.contains(node.frame) {
            let centeredOrigin = NSPoint(
                x: max(0, node.center.x - visible.width / 2),
                y: max(0, node.center.y - visible.height / 2)
            )
            sv.contentView.scroll(to: centeredOrigin)
            sv.reflectScrolledClipView(sv.contentView)
            syncFromScrollView()
        }
    }

    // MARK: - Persistence

    private func loadSourceDiagrams(for references: [DiagramFrameReference]) -> [UUID: Diagram] {
        guard let whiteboardStore else { return [:] }
        var result: [UUID: Diagram] = [:]
        for sourceID in Set(references.map(\.sourceWhiteboardID)) {
            if let sourceNote = whiteboardStore.fetchWhiteboard(id: sourceID) {
                result[sourceID] = DiagramStore.decode(sourceNote.diagramData)
            }
        }
        return result
    }

    func persist() {
        var sourceNotes: [UUID: Note] = [:]
        var sourceDiagrams: [UUID: Diagram] = [:]
        if let whiteboardStore {
            for sourceID in Set(localDiagram.frameReferences.map(\.sourceWhiteboardID)) {
                if let sourceNote = whiteboardStore.fetchWhiteboard(id: sourceID) {
                    sourceNotes[sourceID] = sourceNote
                    sourceDiagrams[sourceID] = DiagramStore.decode(sourceNote.diagramData)
                }
            }
        }

        let split = WhiteboardFrameReferences.split(
            displayed: diagram,
            localReferences: localDiagram.frameReferences,
            sourceDiagrams: sourceDiagrams
        )

        for (sourceID, updatedSource) in split.sourceUpdates {
            guard let sourceNote = sourceNotes[sourceID] else { continue }
            sourceNote.diagramData = DiagramStore.encode(updatedSource)
            let resolvedSource = WhiteboardReferenceSync.resolveDiagram(
                local: updatedSource,
                hostWhiteboardID: sourceID,
                in: whiteboardStore
            )
            WhiteboardReferenceSync.syncContentSummary(for: sourceNote, resolvedDiagram: resolvedSource.diagram)
            sourceNote.updatedAt = Date()
        }

        localDiagram = split.localDiagram
        note.diagramData = DiagramStore.encode(localDiagram)
        syncContentSummary()
        note.updatedAt = Date()
        whiteboardStore?.save()

        let reResolved = WhiteboardReferenceSync.resolveDiagram(
            local: localDiagram,
            hostWhiteboardID: note.id,
            in: whiteboardStore
        )
        if referenceIndex != reResolved.index {
            referenceIndex = reResolved.index
        }

        WhiteboardReferenceSync.postDidChange(whiteboardID: note.id, senderID: instanceID)
        for sourceID in split.sourceUpdates.keys {
            WhiteboardReferenceSync.postDidChange(whiteboardID: sourceID, senderID: instanceID)
        }
    }

    func updateTitle(_ rawTitle: String) {
        let trimmed = rawTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard note.title != trimmed else { return }
        note.title = trimmed
        syncContentSummary()
        note.updatedAt = Date()
        whiteboardStore?.save()
        WhiteboardReferenceSync.postDidChange(whiteboardID: note.id, senderID: instanceID)
    }

    func describeDiagram() -> String {
        DiagramText.describe(diagram, title: note.whiteboardTitle)
    }

    private func syncContentSummary() {
        if WhiteboardReferenceSync.syncContentSummary(for: note, resolvedDiagram: diagram) {
            onContentChanged?()
        }
    }

    func reloadFromModel() {
        guard !isInteracting, editingNodeID == nil else {
            pendingReload = true
            return
        }
        let decodedLocal = DiagramStore.decode(note.diagramData)
        let resolved = WhiteboardReferenceSync.resolveDiagram(
            local: decodedLocal,
            hostWhiteboardID: note.id,
            in: whiteboardStore
        )
        localDiagram = decodedLocal
        if diagram != resolved.diagram {
            diagram = resolved.diagram
        }
        if referenceIndex != resolved.index {
            referenceIndex = resolved.index
        }
        let validNodeIDs = Set(diagram.nodes.map(\.id))
        let validEdgeIDs = Set(diagram.edges.map(\.id))
        selectedNodes.formIntersection(validNodeIDs)
        selectedEdges.formIntersection(validEdgeIDs)
    }

    // MARK: - Undo / Redo

    private func currentSnapshot() -> WhiteboardSnapshot {
        let sourceDiagrams = loadSourceDiagrams(for: localDiagram.frameReferences)
        let split = WhiteboardFrameReferences.split(
            displayed: diagram,
            localReferences: localDiagram.frameReferences,
            sourceDiagrams: sourceDiagrams
        )
        var slices: [FrameSliceKey: FrameSlice] = [:]
        for ref in split.localDiagram.frameReferences {
            let key = FrameSliceKey(sourceWhiteboardID: ref.sourceWhiteboardID, sourceFrameID: ref.sourceFrameID)
            if let sourceDiagram = split.sourceUpdates[ref.sourceWhiteboardID] ?? sourceDiagrams[ref.sourceWhiteboardID] {
                slices[key] = WhiteboardFrameReferences.extractSlice(from: sourceDiagram, frameID: ref.sourceFrameID)
            }
        }
        return WhiteboardSnapshot(
            localDiagram: split.localDiagram,
            frameSlices: slices,
            selectedNodes: selectedNodes,
            selectedEdges: selectedEdges
        )
    }

    private func syncUndoState() {
        canUndo = !undoStack.isEmpty
        canRedo = !redoStack.isEmpty
    }

    private func recordUndo(from before: WhiteboardSnapshot) {
        let after = currentSnapshot()
        guard before.localDiagram != after.localDiagram || before.frameSlices != after.frameSlices else { return }
        undoStack.append(before)
        if undoStack.count > Self.maxHistory {
            undoStack.removeFirst(undoStack.count - Self.maxHistory)
        }
        redoStack.removeAll()
        syncUndoState()
    }

    private func performUndoableMutation(_ mutate: () -> Void) {
        if editingNodeID != nil { endEditing() }
        let before = currentSnapshot()
        mutate()
        recordUndo(from: before)
    }

    private func commitPendingEdits() {
        if editingNodeID != nil { endEditing() }
        if colorBeforeSnapshot != nil { endColorEdit() }
    }

    func beginColorEdit() {
        if colorBeforeSnapshot == nil {
            colorBeforeSnapshot = currentSnapshot()
        }
    }

    func endColorEdit() {
        guard let before = colorBeforeSnapshot else { return }
        colorBeforeSnapshot = nil
        recordUndo(from: before)
    }

    func undo() {
        commitPendingEdits()
        guard let target = undoStack.popLast() else { return }
        redoStack.append(currentSnapshot())
        applySnapshot(target)
    }

    func redo() {
        commitPendingEdits()
        guard let target = redoStack.popLast() else { return }
        undoStack.append(currentSnapshot())
        if undoStack.count > Self.maxHistory {
            undoStack.removeFirst(undoStack.count - Self.maxHistory)
        }
        applySnapshot(target)
    }

    private func applySnapshot(_ snapshot: WhiteboardSnapshot) {
        var modifiedSources: Set<UUID> = []
        if let whiteboardStore {
            var sourceNotes: [UUID: Note] = [:]
            var sourceDiagrams: [UUID: Diagram] = [:]
            for (key, targetSlice) in snapshot.frameSlices {
                let sourceNote = sourceNotes[key.sourceWhiteboardID]
                    ?? whiteboardStore.fetchWhiteboard(id: key.sourceWhiteboardID)
                guard let sourceNote else { continue }
                sourceNotes[key.sourceWhiteboardID] = sourceNote
                let currentSource = sourceDiagrams[key.sourceWhiteboardID] ?? DiagramStore.decode(sourceNote.diagramData)
                let currentSlice = WhiteboardFrameReferences.extractSlice(from: currentSource, frameID: key.sourceFrameID)
                if currentSlice != targetSlice {
                    let updatedSource = WhiteboardFrameReferences.applySlice(
                        targetSlice,
                        to: currentSource,
                        frameID: key.sourceFrameID
                    )
                    sourceDiagrams[key.sourceWhiteboardID] = updatedSource
                    modifiedSources.insert(key.sourceWhiteboardID)
                }
            }
            for sourceID in modifiedSources {
                guard let sourceNote = sourceNotes[sourceID], let updatedSource = sourceDiagrams[sourceID] else { continue }
                sourceNote.diagramData = DiagramStore.encode(updatedSource)
                let resolvedSource = WhiteboardReferenceSync.resolveDiagram(
                    local: updatedSource,
                    hostWhiteboardID: sourceID,
                    in: whiteboardStore
                )
                WhiteboardReferenceSync.syncContentSummary(for: sourceNote, resolvedDiagram: resolvedSource.diagram)
                sourceNote.updatedAt = Date()
            }
        }

        localDiagram = snapshot.localDiagram
        note.diagramData = DiagramStore.encode(localDiagram)
        let resolved = WhiteboardReferenceSync.resolveDiagram(
            local: localDiagram,
            hostWhiteboardID: note.id,
            in: whiteboardStore
        )
        diagram = resolved.diagram
        referenceIndex = resolved.index

        let validNodeIDs = Set(diagram.nodes.map(\.id))
        let validEdgeIDs = Set(diagram.edges.map(\.id))
        selectedNodes = snapshot.selectedNodes.intersection(validNodeIDs)
        selectedEdges = snapshot.selectedEdges.intersection(validEdgeIDs)
        editingNodeID = nil
        interactingNodeID = nil
        marquee = nil
        guides = []
        draft = nil
        dragOrigins = [:]
        resizeOrigins = [:]
        edgeCurveOrigins = [:]
        dragBeforeSnapshot = nil
        resizeBeforeSnapshot = nil
        edgeCurveBeforeSnapshot = nil
        editBeforeSnapshot = nil
        colorBeforeSnapshot = nil
        isInteracting = false
        pendingReload = false
        isPlacingStickyNote = false
        syncUndoState()

        syncContentSummary()
        note.updatedAt = Date()
        whiteboardStore?.save()

        WhiteboardReferenceSync.postDidChange(whiteboardID: note.id, senderID: instanceID)
        for sourceID in modifiedSources {
            WhiteboardReferenceSync.postDidChange(whiteboardID: sourceID, senderID: instanceID)
        }
        focusCanvasIfKey()
    }

    func focusCanvasIfKey() {
        guard let canvasView, let window = canvasView.window, window.isKeyWindow else { return }
        if window.firstResponder !== canvasView {
            window.makeFirstResponder(canvasView)
        }
    }

    /// The point at the centre of the currently visible area (document coords).
    private var visibleCentre: CGPoint {
        if visibleRect.width > 0 { return CGPoint(x: visibleRect.midX, y: visibleRect.midY) }
        return CGPoint(x: documentSize.width / 2, y: documentSize.height / 2)
    }

    // MARK: - Nodes

    /// Appends a newly inserted node, shifts the diagram if it landed at
    /// negative coordinates, and persists.
    private func appendNode(_ node: DiagramNode, startEditing: Bool = false) {
        isPlacingStickyNote = false
        performUndoableMutation {
            diagram.nodes.append(node)
            selectOnly(node: node.id)
            shiftContentIntoBounds()
        }
        if startEditing {
            editBeforeSnapshot = currentSnapshot()
            editingNodeID = node.id
        }
        persist()
    }

    func addNode(_ shape: NodeShape, colorHex: String? = nil, at point: CGPoint? = nil) {
        isPlacingStickyNote = false
        let size = Self.defaultSize(for: shape)
        let centre = point ?? visibleCentre
        var node = DiagramNode(
            shape: shape.rawValue,
            x: centre.x - size.width / 2,
            y: centre.y - size.height / 2,
            width: size.width,
            height: size.height,
            text: "",
            colorHex: colorHex ?? Self.defaultColorHex(for: shape)
        )
        if shape == .stickyNote {
            node.borderWidth = 0
        }
        if point != nil, !node.isFrame {
            node.frameID = frameContaining(centre)
        }
        appendNode(node, startEditing: true)
    }

    static func defaultColorHex(for shape: NodeShape) -> String {
        switch shape {
        case .text: return "#000000"
        case .stickyNote: return "#FDE68A"
        case .frame: return "#F2F2F7"
        case .rectangle, .ellipse: return "#FFFFFF"
        }
    }

    static func defaultSize(for shape: NodeShape) -> CGSize {
        switch shape {
        case .rectangle: return CGSize(width: 150, height: 72)
        case .ellipse: return CGSize(width: 130, height: 90)
        case .stickyNote: return CGSize(width: 160, height: 160)
        case .text: return CGSize(width: 140, height: 40)
        case .frame: return CGSize(width: 360, height: 260)
        }
    }

    /// Handles the `n` hotkey when nothing is selected on the canvas: asks for
    /// a colour on the first use, or immediately enters click-to-place mode
    /// using `rememberedStickyColorHex` from the second use onward.
    func triggerStickyHotkey() {
        guard !hasSelection, editingNodeID == nil, interactingNodeID == nil else { return }
        if rememberedStickyColorHex != nil {
            isPlacingStickyNote = true
        } else {
            pendingStickyColorSelection = true
        }
    }

    /// Stores the chosen sticky note colour and either enters click-to-place mode
    /// (hotkey flow) or inserts at the visible centre immediately (toolbar flow).
    func selectStickyColor(_ hex: String, enterPlacementMode: Bool) {
        rememberedStickyColorHex = hex
        if enterPlacementMode {
            isPlacingStickyNote = true
        } else {
            isPlacingStickyNote = false
            addNode(.stickyNote, colorHex: hex)
        }
    }

    /// Places a sticky note centred at the given document coordinate using the
    /// remembered colour (or the default sticky note colour as a fallback).
    func placeStickyNote(at point: CGPoint) {
        let hex = rememberedStickyColorHex ?? Self.defaultColorHex(for: .stickyNote)
        isPlacingStickyNote = false
        addNode(.stickyNote, colorHex: hex, at: point)
    }

    func cancelStickyPlacement() {
        isPlacingStickyNote = false
    }

    /// Adds a titled container frame at the visible centre.
    func addFrame() {
        let size = Self.defaultSize(for: .frame)
        let centre = visibleCentre
        var node = DiagramNode(
            shape: NodeShape.frame.rawValue,
            x: centre.x - size.width / 2,
            y: centre.y - size.height / 2,
            width: size.width,
            height: size.height,
            text: "",
            colorHex: "#F2F2F7"
        )
        node.borderColorHex = "#C7C7CC"
        node.borderWidth = 1
        node.frameID = diagram.frameContaining(rect: node.frame, excluding: [node.id])
        appendNode(node, startEditing: true)
    }

    /// Inserts a rectangle node holding the given text (e.g. an AI answer) at the
    /// visible centre.
    func addTextNode(_ text: String) {
        let size = CGSize(width: 240, height: 140)
        let centre = visibleCentre
        let node = DiagramNode(
            shape: NodeShape.rectangle.rawValue,
            x: centre.x - size.width / 2,
            y: centre.y - size.height / 2,
            width: size.width,
            height: size.height,
            text: text.trimmingCharacters(in: .whitespacesAndNewlines),
            colorHex: "#FFFFFF"
        )
        appendNode(node)
    }

    /// Inserts an image node (from paste or file import) at the visible centre,
    /// sized to the image's aspect ratio within a sensible default.
    func addImage(_ data: Data, pixelSize: CGSize) {
        let maxSide: CGFloat = 320
        let scale = min(1, maxSide / max(pixelSize.width, pixelSize.height))
        let width = max(40, pixelSize.width * scale)
        let height = max(28, pixelSize.height * scale)
        let centre = visibleCentre
        var node = DiagramNode(
            shape: NodeShape.rectangle.rawValue,
            x: centre.x - width / 2,
            y: centre.y - height / 2,
            width: width,
            height: height,
            text: "",
            colorHex: "#FFFFFF"
        )
        node.imageData = data
        appendNode(node)
    }

    /// Inserts an embed node (Google Doc/Sheet) at the visible centre; returns id.
    @discardableResult
    func addEmbed(url: String, title: String?, text: String?) -> UUID {
        let size = CGSize(width: 480, height: 320)
        let centre = visibleCentre
        var node = DiagramNode(
            shape: NodeShape.rectangle.rawValue,
            x: centre.x - size.width / 2,
            y: centre.y - size.height / 2,
            width: size.width,
            height: size.height,
            text: "",
            colorHex: "#FFFFFF"
        )
        node.embedURL = url
        node.embedTitle = title
        node.embedText = text
        appendNode(node)
        return node.id
    }

    /// Updates an embed node's fetched title/text (e.g. after a refresh).
    func updateEmbed(_ id: UUID, title: String?, text: String?) {
        guard let i = index(of: id), diagram.nodes[i].isEmbed else { return }
        if let title { diagram.nodes[i].embedTitle = title }
        if let text { diagram.nodes[i].embedText = text }
        persist()
    }

    /// Creates an empty copy of a node just to its right (Tab), and selects it.
    func duplicate(_ id: UUID) {
        guard let node = diagram.node(id) else { return }
        var copy = node
        copy.id = UUID()
        copy.x = node.x + node.width + 40
        copy.y = node.y
        copy.text = ""
        copy.groupID = nil // a Tab-duplicate is a standalone figure
        copy.frameID = copy.isFrame
            ? diagram.frameContaining(rect: copy.frame, excluding: [copy.id])
            : frameContaining(copy.center)
        performUndoableMutation {
            diagram.nodes.append(copy)
            selectOnly(node: copy.id)
        }
        persist()
    }

    func index(of id: UUID) -> Int? { diagram.nodes.firstIndex { $0.id == id } }

    func setText(_ id: UUID, _ text: String) {
        guard let i = index(of: id) else { return }
        diagram.nodes[i].text = text
    }

    func setColor(_ id: UUID, _ hex: String) {
        guard index(of: id) != nil else { return }
        performUndoableMutation {
            if let i = index(of: id) { diagram.nodes[i].colorHex = hex }
        }
        persist()
    }

    // Node drag / resize / edge-curve use translations already in document space
    // (the gestures run in the ".document" coordinate space), so no scaling.

    /// Drags every selected node together by the same translation. Selecting a
    /// frame also carries all descendants contained in it (including nested frames).
    func beginGroupDrag() {
        isInteracting = true
        dragBeforeSnapshot = currentSnapshot()
        guides = []
        dragOrigins = [:]
        var moving = selectedNodes
        for id in selectedNodes where diagram.node(id)?.isFrame == true {
            moving.formUnion(diagram.frameDescendants(of: id))
        }
        for id in moving {
            if let node = diagram.node(id) { dragOrigins[id] = CGPoint(x: node.x, y: node.y) }
        }
    }

    func groupDrag(translation raw: CGSize) {
        let translation = snappedTranslation(raw)
        for (id, origin) in dragOrigins {
            guard let i = index(of: id) else { continue }
            diagram.nodes[i].x = origin.x + translation.width
            diagram.nodes[i].y = origin.y + translation.height
        }
        shiftContentIntoBounds()
    }

    /// Grows the canvas on the top/left too: when content is pushed left of / above
    /// the origin, shift the whole diagram right/down so the minimum is 0, then
    /// scroll the viewport by the same amount so nothing visually jumps. Drag
    /// origins are left untouched — the scroll feeds back through the mouse→document
    /// mapping so the dragged element keeps tracking the cursor.
    private func shiftContentIntoBounds() {
        guard !diagram.nodes.isEmpty else { return }
        let minX = diagram.nodes.map(\.x).min() ?? 0
        let minY = diagram.nodes.map(\.y).min() ?? 0
        let dx = minX < 0 ? -minX : 0
        let dy = minY < 0 ? -minY : 0
        guard dx > 0 || dy > 0 else { return }
        for i in diagram.nodes.indices {
            diagram.nodes[i].x += dx
            diagram.nodes[i].y += dy
        }
        for i in localDiagram.frameReferences.indices {
            localDiagram.frameReferences[i].x += dx
            localDiagram.frameReferences[i].y += dy
        }
        guard let scrollView else { return }
        let origin = scrollView.contentView.bounds.origin
        scrollView.contentView.scroll(to: NSPoint(x: origin.x + dx, y: origin.y + dy))
        scrollView.reflectScrolledClipView(scrollView.contentView)
        syncFromScrollView()
    }

    /// Adjusts a raw drag translation so the moving group snaps to nearby
    /// elements, and publishes the guides to draw.
    private func snappedTranslation(_ raw: CGSize) -> CGSize {
        guard !dragOrigins.isEmpty else { guides = []; return raw }
        let movingIDs = Set(dragOrigins.keys)

        // Bounding box of the dragged group at the raw translation.
        var group: CGRect?
        for (id, origin) in dragOrigins {
            guard let node = diagram.node(id) else { continue }
            let rect = CGRect(x: origin.x + raw.width, y: origin.y + raw.height, width: node.width, height: node.height)
            group = group.map { $0.union(rect) } ?? rect
        }
        guard let moving = group else { guides = []; return raw }

        let statics = diagram.nodes.filter { !movingIDs.contains($0.id) }.map(\.frame)
        // Keep the snap distance ~constant on screen regardless of zoom.
        let threshold = 8 / max(magnification, 0.1)
        let result = AlignmentSnapping.snap(moving: moving, statics: statics, threshold: threshold)
        guides = result.guides
        return CGSize(width: raw.width + result.offset.width, height: raw.height + result.offset.height)
    }

    func endGroupDrag() {
        // Re-evaluate which frame each top-level moved node now sits in. Nodes
        // carried along with their parent frame stay inside it (they moved together).
        let referencedNodeIDs = Set(referenceIndex.ownerFrameByNodeID.keys)
        let topLevelMovedIDs = dragOrigins.keys.filter { id in
            guard let node = diagram.node(id) else { return false }
            if let currentFrameID = node.frameID, dragOrigins[currentFrameID] != nil {
                return false
            }
            return true
        }

        var detachedNestedFromSource: [UUID: Set<UUID>] = [:]

        // Pass 1: Update moved frames first (using strict full-enclosure containment).
        for id in topLevelMovedIDs {
            guard let i = index(of: id), diagram.nodes[i].isFrame else { continue }
            let descendants = diagram.frameDescendants(of: id)
            var excluded = descendants
            excluded.insert(id)
            let containsReferencedFrame = !referenceIndex.isReferencedNode(id)
                && descendants.contains { referenceIndex.isReferencedFrame($0) }
            if referenceIndex.isReferencedFrame(id) || containsReferencedFrame {
                excluded.formUnion(referencedNodeIDs)
            }
            let newFrameID = diagram.frameContaining(rect: diagram.nodes[i].frame, excluding: excluded)

            // If a nested frame inside a referenced frame was dragged out of that
            // referenced frame, detach any external references to it before persist().
            if !referenceIndex.isReferencedFrame(id),
               let ownerRef = referenceIndex.reference(forNode: id) {
                let staysInOwner = newFrameID.map { ownerRef.memberNodeIDs.contains($0) } ?? false
                if !staysInOwner {
                    let movedSubFrames = descendants.filter {
                        diagram.node($0)?.isFrame == true && ownerRef.memberNodeIDs.contains($0)
                    }
                    var ids = Set(movedSubFrames)
                    ids.insert(id)
                    detachedNestedFromSource[ownerRef.reference.sourceWhiteboardID, default: []].formUnion(ids)
                }
            }

            diagram.nodes[i].frameID = newFrameID
        }

        // Pass 2: Update moved non-frame nodes (using centre-point containment).
        for id in topLevelMovedIDs {
            guard let i = index(of: id), !diagram.nodes[i].isFrame else { continue }
            diagram.nodes[i].frameID = diagram.frameContaining(point: diagram.nodes[i].center, excluding: [id])
        }

        if !detachedNestedFromSource.isEmpty, let whiteboardStore {
            for (sourceID, frameIDs) in detachedNestedFromSource {
                WhiteboardReferenceSync.detachReferences(
                    toSourceWhiteboard: sourceID,
                    frameIDs: frameIDs,
                    in: whiteboardStore,
                    senderID: instanceID
                )
            }
        }

        dragOrigins = [:]
        guides = []
        isInteracting = false
        if let before = dragBeforeSnapshot {
            dragBeforeSnapshot = nil
            recordUndo(from: before)
        }
        persist()
        flushPendingReloadIfNeeded()
    }

    func beginResize(_ id: UUID) {
        isInteracting = true
        if resizeBeforeSnapshot == nil {
            resizeBeforeSnapshot = currentSnapshot()
        }
        if resizeOrigins[id] == nil, let node = diagram.node(id) {
            resizeOrigins[id] = CGSize(width: node.width, height: node.height)
        }
    }

    func resize(_ id: UUID, translation: CGSize) {
        guard let i = index(of: id), let origin = resizeOrigins[id] else { return }
        // Images keep their aspect ratio (driven by the horizontal drag) so they
        // never distort; shapes resize freely on both axes.
        if diagram.nodes[i].isImage, origin.height > 0 {
            let aspect = origin.width / origin.height
            let width = max(40, origin.width + translation.width)
            diagram.nodes[i].width = width
            diagram.nodes[i].height = max(28, width / aspect)
        } else {
            diagram.nodes[i].width = max(40, origin.width + translation.width)
            diagram.nodes[i].height = max(28, origin.height + translation.height)
        }
    }

    func endResize(_ id: UUID) {
        resizeOrigins[id] = nil
        isInteracting = false
        if let before = resizeBeforeSnapshot {
            resizeBeforeSnapshot = nil
            recordUndo(from: before)
        }
        persist()
        flushPendingReloadIfNeeded()
    }

    // MARK: - Edges

    func updateDraft(from id: UUID, at point: CGPoint) {
        isInteracting = true
        draft = DraftConnection(from: id, current: point)
    }

    func finishDraft(at point: CGPoint) {
        defer {
            draft = nil
            isInteracting = false
            flushPendingReloadIfNeeded()
        }
        guard let draft else { return }
        guard let targetID = hitTestNode(at: point),
              let target = diagram.node(targetID),
              target.id != draft.from else { return }
        if !diagram.edges.contains(where: { $0.from == draft.from && $0.to == target.id }) {
            performUndoableMutation {
                diagram.edges.append(DiagramEdge(from: draft.from, to: target.id, hasArrow: true))
                selectOnly(edge: diagram.edges.last!.id)
            }
            persist()
        }
    }

    /// Applies an edit to every selected edge.
    private func mutateSelectedEdges(recordUndo shouldRecord: Bool = true, _ change: (inout DiagramEdge) -> Void) {
        if shouldRecord, editingNodeID != nil { endEditing() }
        let before = shouldRecord ? currentSnapshot() : nil
        for id in selectedEdges {
            if let i = diagram.edges.firstIndex(where: { $0.id == id }) { change(&diagram.edges[i]) }
        }
        if let before { recordUndo(from: before) }
        persist()
    }

    func setArrows(atStart: Bool, atEnd: Bool) {
        mutateSelectedEdges { $0.arrowAtStart = atStart; $0.hasArrow = atEnd }
    }
    func setDashedForSelectedEdges(_ value: Bool) { mutateSelectedEdges { $0.dashed = value } }
    func setThicknessForSelectedEdges(_ value: Double) { mutateSelectedEdges { $0.thickness = value } }
    func setColorForSelectedEdges(_ hex: String) {
        mutateSelectedEdges(recordUndo: colorBeforeSnapshot == nil) { $0.colorHex = hex }
    }

    func setColorForSelectedNodes(_ hex: String) {
        mutateSelectedNodes(recordUndo: colorBeforeSnapshot == nil) { $0.colorHex = hex }
    }
    func setBorderColorForSelectedNodes(_ hex: String) {
        mutateSelectedNodes(recordUndo: colorBeforeSnapshot == nil) { $0.borderColorHex = hex }
    }
    func setBorderWidthForSelectedNodes(_ value: Double) {
        mutateSelectedNodes { $0.borderWidth = value }
    }

    private func mutateSelectedNodes(recordUndo shouldRecord: Bool = true, _ change: (inout DiagramNode) -> Void) {
        if shouldRecord, editingNodeID != nil { endEditing() }
        let before = shouldRecord ? currentSnapshot() : nil
        for id in selectedNodes {
            if let i = index(of: id) { change(&diagram.nodes[i]) }
        }
        if let before { recordUndo(from: before) }
        persist()
    }

    struct EdgeGeometry {
        var a: CGPoint
        var b: CGPoint
        var control: CGPoint
        var handle: CGPoint
    }

    func edgeGeometry(_ edge: DiagramEdge) -> EdgeGeometry? {
        guard let na = diagram.node(edge.from), let nb = diagram.node(edge.to) else { return nil }
        let mid = CGPoint(x: (na.center.x + nb.center.x) / 2, y: (na.center.y + nb.center.y) / 2)
        let dx = edge.curveDX ?? 0, dy = edge.curveDY ?? 0
        let handle = CGPoint(x: mid.x + dx, y: mid.y + dy)
        let control = CGPoint(x: mid.x + 2 * dx, y: mid.y + 2 * dy)
        let a = DiagramGeometry.borderPoint(of: na.frame, shape: na.nodeShape, towards: control)
        let b = DiagramGeometry.borderPoint(of: nb.frame, shape: nb.nodeShape, towards: control)
        return EdgeGeometry(a: a, b: b, control: control, handle: handle)
    }

    func beginEdgeCurve(_ id: UUID) {
        isInteracting = true
        if edgeCurveBeforeSnapshot == nil {
            edgeCurveBeforeSnapshot = currentSnapshot()
        }
        if edgeCurveOrigins[id] == nil, let e = diagram.edges.first(where: { $0.id == id }) {
            edgeCurveOrigins[id] = CGVector(dx: e.curveDX ?? 0, dy: e.curveDY ?? 0)
        }
    }

    func dragEdgeCurve(_ id: UUID, translation: CGSize) {
        guard let i = diagram.edges.firstIndex(where: { $0.id == id }), let origin = edgeCurveOrigins[id] else { return }
        diagram.edges[i].curveDX = origin.dx + translation.width
        diagram.edges[i].curveDY = origin.dy + translation.height
    }

    func endEdgeCurve(_ id: UUID) {
        edgeCurveOrigins[id] = nil
        isInteracting = false
        if let before = edgeCurveBeforeSnapshot {
            edgeCurveBeforeSnapshot = nil
            recordUndo(from: before)
        }
        persist()
        flushPendingReloadIfNeeded()
    }

    // MARK: - Selection / deletion

    // MARK: - Hit testing (document coordinates, from AppKit mouse events)

    /// Topmost node whose frame contains `point`.
    func hitTestNode(at point: CGPoint) -> UUID? {
        // Regular nodes (rendered on top) win over frames; only fall back to a
        // frame (deepest/topmost first) when the click missed every child.
        if let node = diagram.nodes.last(where: { !$0.isFrame && $0.frame.contains(point) }) {
            return node.id
        }
        return diagram.orderedFrames.last(where: { $0.frame.contains(point) })?.id
    }

    /// The deepest/top-most frame whose bounds contain `point` (excluding `excluding`).
    func frameContaining(_ point: CGPoint, excluding: UUID? = nil) -> UUID? {
        diagram.frameContaining(point: point, excluding: excluding.map { [$0] } ?? [])
    }

    /// The deepest/top-most frame that strictly encloses `rect` (excluding `excluding`).
    func frameContaining(frame rect: CGRect, excluding: Set<UUID> = []) -> UUID? {
        diagram.frameContaining(rect: rect, excluding: excluding)
    }

    /// Ids of the nodes contained in a frame.
    func children(ofFrame frameID: UUID) -> [UUID] {
        diagram.nodes.filter { $0.frameID == frameID }.map(\.id)
    }

    /// Nearest edge within a (zoom-aware) tolerance of `point`.
    func hitTestEdge(at point: CGPoint, threshold: CGFloat = 8) -> UUID? {
        let tolerance = threshold / max(magnification, 0.1)
        var best: (id: UUID, dist: CGFloat)?
        for edge in diagram.edges {
            guard let g = edgeGeometry(edge) else { continue }
            let d = edge.isCurved
                ? DiagramGeometry.distanceToQuadratic(from: point, a: g.a, control: g.control, b: g.b)
                : DiagramGeometry.distance(from: point, toSegment: g.a, g.b)
            if d < tolerance, best == nil || d < best!.dist { best = (edge.id, d) }
        }
        return best?.id
    }

    // Handle grab regions (document coords). Kept generous for easy grabbing.
    func connectionHandleCenter(for node: DiagramNode) -> CGPoint {
        CGPoint(x: node.x + node.width + 10, y: node.y + node.height / 2)
    }
    func resizeHandleCenter(for node: DiagramNode) -> CGPoint {
        CGPoint(x: node.x + node.width, y: node.y + node.height)
    }
    func connectionHandleRect(for node: DiagramNode) -> CGRect {
        CGRect(origin: .zero, size: .init(width: 22, height: 22))
            .offsetBy(dx: connectionHandleCenter(for: node).x - 11, dy: connectionHandleCenter(for: node).y - 11)
    }
    func resizeHandleRect(for node: DiagramNode) -> CGRect {
        CGRect(origin: .zero, size: .init(width: 22, height: 22))
            .offsetBy(dx: resizeHandleCenter(for: node).x - 11, dy: resizeHandleCenter(for: node).y - 11)
    }
    func curveHandleRect(at handle: CGPoint) -> CGRect {
        CGRect(x: handle.x - 11, y: handle.y - 11, width: 22, height: 22)
    }

    // MARK: - Selection

    var singleNode: UUID? { (selectedNodes.count == 1 && selectedEdges.isEmpty) ? selectedNodes.first : nil }
    var singleEdge: UUID? { (selectedEdges.count == 1 && selectedNodes.isEmpty) ? selectedEdges.first : nil }
    var hasSelection: Bool { !selectedNodes.isEmpty || !selectedEdges.isEmpty }
    func isNodeSelected(_ id: UUID) -> Bool { selectedNodes.contains(id) }
    func isEdgeSelected(_ id: UUID) -> Bool { selectedEdges.contains(id) }

    func selectOnly(node id: UUID) { selectedNodes = [id]; selectedEdges = []; editingNodeID = nil; interactingNodeID = nil }
    func selectOnly(edge id: UUID) { selectedEdges = [id]; selectedNodes = []; editingNodeID = nil; interactingNodeID = nil }
    func clearSelection() { selectedNodes = []; selectedEdges = []; editingNodeID = nil; interactingNodeID = nil }

    func toggleNode(_ id: UUID) {
        if selectedNodes.contains(id) { selectedNodes.remove(id) } else { selectedNodes.insert(id) }
        editingNodeID = nil
    }

    // MARK: - Grouping

    var canGroup: Bool {
        guard selectedNodes.count >= 2 else { return false }
        let owners = Set(selectedNodes.map { referenceIndex.ownerFrameByNodeID[$0] })
        return owners.count == 1
    }
    var canUngroup: Bool { selectedNodes.contains { diagram.node($0)?.groupID != nil } }

    private func groupMembers(_ groupID: UUID) -> [UUID] {
        diagram.nodes.filter { $0.groupID == groupID }.map(\.id)
    }

    /// Selects a node; if it belongs to a group, selects the whole group.
    func selectNodeIncludingGroup(_ id: UUID) {
        if let gid = diagram.node(id)?.groupID {
            selectedNodes = Set(groupMembers(gid))
            selectedEdges = []
            editingNodeID = nil
        } else {
            selectOnly(node: id)
        }
    }

    /// Cmd-click toggle that treats a whole group as one unit.
    func toggleNodeIncludingGroup(_ id: UUID) {
        guard let gid = diagram.node(id)?.groupID else { toggleNode(id); return }
        let members = Set(groupMembers(gid))
        if members.isSubset(of: selectedNodes) { selectedNodes.subtract(members) }
        else { selectedNodes.formUnion(members) }
        editingNodeID = nil
    }

    /// Extends the current selection to include every member of any partially
    /// selected group (so groups stay whole after a marquee).
    func expandSelectionToGroups() {
        let gids = Set(selectedNodes.compactMap { diagram.node($0)?.groupID })
        guard !gids.isEmpty else { return }
        for node in diagram.nodes where node.groupID.map(gids.contains) == true {
            selectedNodes.insert(node.id)
        }
    }

    /// Bounding boxes (padded) of every fully-selected group, for the outline.
    func selectedGroupBounds() -> [CGRect] {
        let gids = Set(selectedNodes.compactMap { diagram.node($0)?.groupID })
        var rects: [CGRect] = []
        for gid in gids {
            let members = diagram.nodes.filter { $0.groupID == gid }
            guard let first = members.first, members.allSatisfy({ selectedNodes.contains($0.id) }) else { continue }
            var rect = first.frame
            for member in members.dropFirst() { rect = rect.union(member.frame) }
            rects.append(rect.insetBy(dx: -6, dy: -6))
        }
        return rects
    }

    /// Groups the selected nodes under a fresh id.
    func groupSelection() {
        guard canGroup else { return }
        let gid = UUID()
        performUndoableMutation {
            for id in selectedNodes { if let i = index(of: id) { diagram.nodes[i].groupID = gid } }
        }
        objectWillChange.send()
        persist()
    }

    /// Removes grouping from the selected nodes.
    func ungroupSelection() {
        var changed = false
        performUndoableMutation {
            for id in selectedNodes where diagram.node(id)?.groupID != nil {
                if let i = index(of: id) { diagram.nodes[i].groupID = nil; changed = true }
            }
        }
        if changed { objectWillChange.send(); persist() }
    }
    func toggleEdge(_ id: UUID) {
        if selectedEdges.contains(id) { selectedEdges.remove(id) } else { selectedEdges.insert(id) }
        editingNodeID = nil
    }

    /// Selects nodes intersecting the rectangle plus edges whose both endpoints
    /// are selected (rubber-band).
    func selectInMarquee(_ rect: CGRect) {
        selectedNodes = Set(diagram.nodes.filter { $0.frame.intersects(rect) }.map(\.id))
        selectedEdges = Set(diagram.edges.filter { selectedNodes.contains($0.from) && selectedNodes.contains($0.to) }.map(\.id))
        editingNodeID = nil
    }

    func finishMarquee() {
        if let rect = marquee, rect.width > 3 || rect.height > 3 {
            selectInMarquee(rect)
            expandSelectionToGroups()
        }
        marquee = nil
    }

    func beginEditing(_ id: UUID) {
        selectOnly(node: id)
        // Image/embed nodes have no editable text.
        guard let node = diagram.node(id), !node.isImage, !node.isEmbed else { return }
        editBeforeSnapshot = currentSnapshot()
        editingNodeID = id
    }

    /// Starts inline editing by replacing existing text with the first typed
    /// character, capturing the pre-edit snapshot beforehand so undo restores
    /// the original label.
    func beginTypeToEdit(_ id: UUID, initialText: String) {
        selectOnly(node: id)
        guard let i = index(of: id), !diagram.nodes[i].isImage, !diagram.nodes[i].isEmbed else { return }
        editBeforeSnapshot = currentSnapshot()
        diagram.nodes[i].text = initialText
        editingNodeID = id
    }

    func endEditing() {
        guard editingNodeID != nil else { return }
        editingNodeID = nil
        if let before = editBeforeSnapshot {
            editBeforeSnapshot = nil
            recordUndo(from: before)
        }
        persist()
        flushPendingReloadIfNeeded()
    }

    /// Activates a WebView embed so it receives mouse/scroll events.
    func beginInteracting(_ id: UUID) {
        selectOnly(node: id)
        interactingNodeID = id
    }
    func endInteracting() {
        if interactingNodeID != nil { interactingNodeID = nil }
    }

    func deleteSelection() {
        guard hasSelection else { return }
        let deletedReferencedFrames = Set(selectedNodes.filter { referenceIndex.isReferencedFrame($0) })
        let deletedLocalFrames = Set(selectedNodes.filter {
            !referenceIndex.isReferencedNode($0) && diagram.node($0)?.isFrame == true
        })

        var deletedNestedFramesBySource: [UUID: Set<UUID>] = [:]
        for id in selectedNodes where !referenceIndex.isReferencedFrame(id) && diagram.node(id)?.isFrame == true {
            if let ownerRef = referenceIndex.reference(forNode: id) {
                deletedNestedFramesBySource[ownerRef.reference.sourceWhiteboardID, default: []].insert(id)
            }
        }

        if !deletedLocalFrames.isEmpty, let whiteboardStore {
            WhiteboardReferenceSync.detachReferences(
                toSourceWhiteboard: note.id,
                frameIDs: deletedLocalFrames,
                sourceDiagramOverride: localDiagram,
                in: whiteboardStore,
                senderID: instanceID
            )
        }
        if !deletedNestedFramesBySource.isEmpty, let whiteboardStore {
            for (sourceID, frameIDs) in deletedNestedFramesBySource {
                WhiteboardReferenceSync.detachReferences(
                    toSourceWhiteboard: sourceID,
                    frameIDs: frameIDs,
                    in: whiteboardStore,
                    senderID: instanceID
                )
            }
        }

        performUndoableMutation {
            let preDeleteDiagram = diagram
            var nodesToRemove = selectedNodes
            for refFrameID in deletedReferencedFrames {
                if let resolvedRef = referenceIndex.byFrameID[refFrameID] {
                    nodesToRemove.formUnion(resolvedRef.memberNodeIDs)
                }
            }
            diagram.nodes.removeAll { nodesToRemove.contains($0.id) }
            diagram.edges.removeAll {
                nodesToRemove.contains($0.from)
                    || nodesToRemove.contains($0.to)
                    || selectedEdges.contains($0.id)
            }
            // Re-parent any surviving nodes whose parent frame was removed to
            // the nearest surviving ancestor frame (or nil if none).
            for i in diagram.nodes.indices {
                if let parentID = diagram.nodes[i].frameID, nodesToRemove.contains(parentID) {
                    diagram.nodes[i].frameID = preDeleteDiagram.survivingFrameAncestor(
                        of: parentID,
                        removing: nodesToRemove
                    )
                }
            }
            clearSelection()
        }
        persist()
    }

    // MARK: - Frame references

    struct FrameReferenceClipboard: Equatable, Sendable {
        var sourceWhiteboardID: UUID
        var sourceFrameID: UUID
    }

    private static var frameReferenceClipboard: FrameReferenceClipboard?

    func availableFramesToReference() -> [WhiteboardFrameCatalogGroup] {
        guard let whiteboardStore else { return [] }
        let whiteboards = whiteboardStore.fetchWhiteboards().map {
            (id: $0.id, title: $0.whiteboardTitle, diagram: DiagramStore.decode($0.diagramData))
        }
        let existing = Set(localDiagram.frameReferences.map {
            FrameSliceKey(sourceWhiteboardID: $0.sourceWhiteboardID, sourceFrameID: $0.sourceFrameID)
        })
        return WhiteboardFrameReferences.availableFrames(
            in: whiteboards,
            excluding: note.id,
            alreadyReferenced: existing
        )
    }

    @discardableResult
    func addFrameReference(sourceWhiteboardID: UUID, sourceFrameID: UUID, at point: CGPoint? = nil) -> Bool {
        guard sourceWhiteboardID != note.id else { return false }
        if let existing = localDiagram.frameReferences.first(where: {
            $0.sourceWhiteboardID == sourceWhiteboardID && $0.sourceFrameID == sourceFrameID
        }) {
            selectOnly(node: existing.sourceFrameID)
            return false
        }
        if diagram.node(sourceFrameID) != nil {
            selectOnly(node: sourceFrameID)
            return false
        }
        guard let whiteboardStore,
              let sourceNote = whiteboardStore.fetchWhiteboard(id: sourceWhiteboardID) else {
            return false
        }
        let sourceDiagram = DiagramStore.decode(sourceNote.diagramData)
        guard let sourceFrame = sourceDiagram.nodes.first(where: { $0.id == sourceFrameID && $0.isFrame }) else {
            return false
        }
        let sourceDescendants = sourceDiagram.frameDescendants(of: sourceFrameID)
        let sourceAncestors = Set(sourceDiagram.frameAncestors(of: sourceFrameID))
        let existingFromSameSource = Set(
            localDiagram.frameReferences
                .filter { $0.sourceWhiteboardID == sourceWhiteboardID }
                .map(\.sourceFrameID)
        )
        if !existingFromSameSource.isDisjoint(with: sourceDescendants.union(sourceAncestors)) {
            return false
        }
        let centre = point ?? visibleCentre
        let placedX = centre.x - sourceFrame.width / 2
        let placedY = centre.y - sourceFrame.height / 2
        let placedRect = CGRect(x: placedX, y: placedY, width: sourceFrame.width, height: sourceFrame.height)
        let parentLocalFrameID = diagram.frameContaining(
            rect: placedRect,
            excluding: Set(referenceIndex.ownerFrameByNodeID.keys)
        )
        let ref = DiagramFrameReference(
            sourceWhiteboardID: sourceWhiteboardID,
            sourceFrameID: sourceFrameID,
            x: placedX,
            y: placedY,
            frameID: parentLocalFrameID
        )
        performUndoableMutation {
            localDiagram.frameReferences.append(ref)
            let resolved = WhiteboardReferenceSync.resolveDiagram(
                local: localDiagram,
                hostWhiteboardID: note.id,
                in: whiteboardStore
            )
            diagram = resolved.diagram
            referenceIndex = resolved.index
            selectOnly(node: sourceFrameID)
            shiftContentIntoBounds()
        }
        persist()
        return true
    }

    @discardableResult
    func detachFrameReference(_ frameID: UUID) -> UUID? {
        guard let refInfo = referenceIndex.byFrameID[frameID],
              let whiteboardStore,
              let sourceNote = whiteboardStore.fetchWhiteboard(id: refInfo.reference.sourceWhiteboardID) else {
            return nil
        }
        let sourceDiagram = DiagramStore.decode(sourceNote.diagramData)
        let currentLocal = WhiteboardFrameReferences.split(
            displayed: diagram,
            localReferences: localDiagram.frameReferences,
            sourceDiagrams: [refInfo.reference.sourceWhiteboardID: sourceDiagram]
        ).localDiagram
        guard let detached = WhiteboardFrameReferences.detach(
            frameID: frameID,
            in: currentLocal,
            sourceDiagram: sourceDiagram
        ) else {
            return nil
        }
        performUndoableMutation {
            localDiagram = detached.diagram
            let resolved = WhiteboardReferenceSync.resolveDiagram(
                local: localDiagram,
                hostWhiteboardID: note.id,
                in: whiteboardStore
            )
            diagram = resolved.diagram
            referenceIndex = resolved.index
            selectOnly(node: detached.newFrameID)
        }
        persist()
        return detached.newFrameID
    }

    func copyFrameReference(_ frameID: UUID) {
        let target: FrameReferenceClipboard
        if let refInfo = referenceIndex.byFrameID[frameID] {
            target = FrameReferenceClipboard(
                sourceWhiteboardID: refInfo.reference.sourceWhiteboardID,
                sourceFrameID: refInfo.reference.sourceFrameID
            )
        } else if diagram.node(frameID)?.isFrame == true,
                  let ownerRef = referenceIndex.reference(forNode: frameID) {
            target = FrameReferenceClipboard(
                sourceWhiteboardID: ownerRef.reference.sourceWhiteboardID,
                sourceFrameID: frameID
            )
        } else if diagram.node(frameID)?.isFrame == true {
            target = FrameReferenceClipboard(
                sourceWhiteboardID: note.id,
                sourceFrameID: frameID
            )
        } else {
            return
        }
        Self.frameReferenceClipboard = target
        Self.clipboard = nil
        Self.internalCopyChangeCount = NSPasteboard.general.changeCount
    }

    // MARK: - Clipboard (in-process, shared across whiteboard windows)

    /// A fragment: the copied nodes plus edges entirely between them.
    private static var clipboard: Diagram?
    /// The system pasteboard's changeCount at our last internal copy — lets paste
    /// tell an in-app figure copy from an externally-copied image.
    private static var internalCopyChangeCount = -1

    func copySelection() {
        guard !selectedNodes.isEmpty else { return }
        Self.frameReferenceClipboard = nil
        let nodes = diagram.nodes.filter { selectedNodes.contains($0.id) }
        let edges = diagram.edges.filter { selectedNodes.contains($0.from) && selectedNodes.contains($0.to) }
        Self.clipboard = Diagram(nodes: nodes, edges: edges)
        Self.internalCopyChangeCount = NSPasteboard.general.changeCount
    }

    func cutSelection() {
        copySelection()
        deleteSelection()
    }

    func pasteClipboard() {
        // An image copied from elsewhere (pasteboard changed since our last
        // in-app copy) wins over a stale figure fragment.
        let pasteboard = NSPasteboard.general
        if pasteboard.changeCount != Self.internalCopyChangeCount,
           WhiteboardImage.pasteboardHasImage(pasteboard),
           let (data, size) = WhiteboardImage.fromPasteboard(pasteboard) {
            addImage(data, pixelSize: size)
            return
        }
        if let refClip = Self.frameReferenceClipboard {
            addFrameReference(sourceWhiteboardID: refClip.sourceWhiteboardID, sourceFrameID: refClip.sourceFrameID)
            return
        }
        guard let fragment = Self.clipboard, !fragment.nodes.isEmpty else { return }
        var idMap: [UUID: UUID] = [:]
        for node in fragment.nodes {
            idMap[node.id] = UUID()
        }
        // Remap group ids so pasted copies form their own groups (not merge into
        // the originals).
        var groupMap: [UUID: UUID] = [:]
        var newNodes: [DiagramNode] = []
        for var node in fragment.nodes {
            let newID = idMap[node.id] ?? UUID()
            node.id = newID; node.x += 24; node.y += 24
            if let oldFID = node.frameID, let mappedFID = idMap[oldFID] {
                node.frameID = mappedFID
            } else {
                node.frameID = node.isFrame
                    ? diagram.frameContaining(rect: node.frame)
                    : diagram.frameContaining(point: node.center)
            }
            if let gid = node.groupID {
                node.groupID = groupMap[gid] ?? {
                    let mapped = UUID(); groupMap[gid] = mapped; return mapped
                }()
            }
            newNodes.append(node)
        }
        var newEdges: [DiagramEdge] = []
        for var edge in fragment.edges {
            guard let from = idMap[edge.from], let to = idMap[edge.to] else { continue }
            edge.id = UUID(); edge.from = from; edge.to = to
            newEdges.append(edge)
        }
        performUndoableMutation {
            diagram.nodes.append(contentsOf: newNodes)
            diagram.edges.append(contentsOf: newEdges)
            selectedNodes = Set(newNodes.map(\.id))
            selectedEdges = Set(newEdges.map(\.id))
            editingNodeID = nil
        }
        // Cascade so a repeated paste doesn't stack exactly.
        Self.clipboard = Diagram(
            nodes: fragment.nodes.map { var n = $0; n.x += 24; n.y += 24; return n },
            edges: fragment.edges
        )
        persist()
    }

    // MARK: - Zoom (commands the scroll view)

    private func clamp(_ m: CGFloat) -> CGFloat { min(max(m, Self.minMagnification), Self.maxMagnification) }

    func zoomStep(_ factor: CGFloat) {
        guard let sv = scrollView else { return }
        let centre = CGPoint(x: sv.contentView.bounds.midX, y: sv.contentView.bounds.midY)
        sv.setMagnification(clamp(sv.magnification * factor), centeredAt: centre)
        syncFromScrollView()
    }

    func resetZoom() {
        guard let sv = scrollView else { return }
        let centre = CGPoint(x: sv.contentView.bounds.midX, y: sv.contentView.bounds.midY)
        sv.setMagnification(1, centeredAt: centre)
        syncFromScrollView()
    }

    func fitToContent() {
        guard let sv = scrollView, let bounds = contentBounds() else { return }
        sv.magnify(toFit: bounds.insetBy(dx: -40, dy: -40))
        syncFromScrollView()
    }

    /// Mirrors the scroll view's current magnification + visible rect into the
    /// published properties (called by the coordinator on scroll/zoom).
    func syncFromScrollView() {
        guard let sv = scrollView else { return }
        magnification = sv.magnification
        visibleRect = sv.documentVisibleRect
    }

    // MARK: - Minimap

    /// Bounding box of all nodes in document coordinates (nil if empty).
    func contentBounds() -> CGRect? {
        guard let first = diagram.nodes.first else { return nil }
        var rect = first.frame
        for node in diagram.nodes.dropFirst() { rect = rect.union(node.frame) }
        return rect
    }
}

/// Which group of selected elements a colour popover targets.
private enum ColorTarget: String, Identifiable { case nodes, nodeBorders, edges; var id: String { rawValue } }

/// Title + message for the Miro export result alert.
private struct ExportAlert { var title: String; var message: String }

/// A pending export awaiting a target-board choice.
private struct ExportRequest: Identifiable {
    let id = UUID()
    let scope: MiroExportScope
    let diagram: Diagram
}

/// Sheet that lets the user pick the target Miro board (fetched live) or enter a
/// board URL/id manually, then triggers or resumes the export.
private struct MiroBoardPickerSheet: View {
    let service: MiroExportService
    let noteID: UUID
    let scope: MiroExportScope
    let diagram: Diagram
    let defaultBoard: String
    var onCancel: () -> Void
    var onExport: (_ boardRef: String, _ resumeFrom: MiroExportCheckpoint?) -> Void

    @State private var boards: [MiroBoardSummary] = []
    @State private var loading = true
    @State private var loadError: String?
    @State private var selection: String?
    @State private var manualRef = ""
    @State private var useManual = false
    @State private var checkpointsByBoardID: [String: MiroExportCheckpoint] = [:]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Export to Miro").font(.headline)
            Text("\(diagram.nodes.count) element(s) will be copied to the selected board.")
                .font(.caption).foregroundStyle(.secondary)

            if loading {
                HStack(spacing: 8) { ProgressView().controlSize(.small); Text("Loading boards…") }
                    .frame(maxWidth: .infinity, minHeight: 180)
            } else if !useManual {
                if let loadError {
                    Text(loadError).font(.caption).foregroundStyle(.red)
                }
                List(selection: $selection) {
                    ForEach(boards) { board in
                        HStack {
                            Text(board.name)
                            Spacer()
                            if checkpointsByBoardID[board.id] != nil {
                                Image(systemName: "arrow.clockwise.circle")
                                    .foregroundStyle(.orange)
                                    .help("Interrupted export available")
                            }
                        }
                        .tag(Optional(board.id))
                    }
                }
                .frame(height: 200)
                .border(Color.secondary.opacity(0.2))
            } else {
                TextField("Board URL or ID", text: $manualRef)
                    .textFieldStyle(.roundedBorder)
                    .frame(minHeight: 180, alignment: .top)
            }

            Toggle("Enter board URL/ID manually", isOn: $useManual)
                .toggleStyle(.checkbox)

            if let cp = activeCheckpoint {
                let doneNodes = cp.exportedNodeCount(in: diagram)
                let doneEdges = cp.exportedEdgeCount(in: diagram)
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "arrow.clockwise.circle.fill")
                        .foregroundStyle(.orange)
                    Text("Interrupted export found: \(doneNodes) of \(diagram.nodes.count) element(s) and \(doneEdges) of \(diagram.edges.count) connection(s) already created.")
                        .font(.caption)
                }
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 6))
            }

            HStack {
                Spacer()
                Button("Cancel", role: .cancel, action: onCancel)
                    .keyboardShortcut(.cancelAction)
                if let cp = activeCheckpoint {
                    Button("Start Over") { onExport(chosenRef, nil) }
                        .disabled(chosenRef.isEmpty)
                    Button("Resume") { onExport(chosenRef, cp) }
                        .keyboardShortcut(.defaultAction)
                        .disabled(chosenRef.isEmpty)
                } else {
                    Button("Export") { onExport(chosenRef, nil) }
                        .keyboardShortcut(.defaultAction)
                        .disabled(chosenRef.isEmpty)
                }
            }
        }
        .padding(20)
        .frame(width: 420)
        .task { await load() }
    }

    private var chosenRef: String {
        useManual ? manualRef.trimmingCharacters(in: .whitespacesAndNewlines) : (selection ?? "")
    }

    private var activeCheckpoint: MiroExportCheckpoint? {
        guard let boardID = MiroBoardID.parse(chosenRef) else { return nil }
        return checkpointsByBoardID[boardID]
    }

    private func load() async {
        loading = true
        defer { loading = false }

        let matching = service.checkpoints(for: noteID, scope: scope)
            .filter { $0.matches(diagram: diagram, scope: scope) }
        checkpointsByBoardID = Dictionary(uniqueKeysWithValues: matching.map { ($0.boardID, $0) })

        let latestCheckpoint = matching.first
        manualRef = latestCheckpoint?.boardRef ?? defaultBoard

        do {
            let fetched = try await service.boards()
            boards = fetched
            if let latestCheckpoint, fetched.contains(where: { $0.id == latestCheckpoint.boardID }) {
                selection = latestCheckpoint.boardID
            } else if let latestCheckpoint {
                // Interrupted export targeted a board outside the fetched list — open manual field so it can be resumed.
                useManual = true
                manualRef = latestCheckpoint.boardRef
            } else {
                // Preselect the configured default board if it's in the list.
                let defaultID = MiroBoardID.parse(defaultBoard)
                selection = fetched.first(where: { $0.id == defaultID })?.id ?? fetched.first?.id
                if fetched.isEmpty { useManual = true }
            }
        } catch {
            loadError = error.localizedDescription
            useManual = true
        }
    }
}

/// Sheet that lets the user pick a frame from another whiteboard to embed as a live reference.
private struct FrameReferencePickerSheet: View {
    let groups: [WhiteboardFrameCatalogGroup]
    var onCancel: () -> Void
    var onSelect: (_ sourceWhiteboardID: UUID, _ sourceFrameID: UUID) -> Void

    @State private var query = ""

    private var filteredGroups: [WhiteboardFrameCatalogGroup] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return groups }
        return groups.compactMap { group in
            if group.title.localizedCaseInsensitiveContains(trimmed) {
                return group
            }
            let matchingFrames = group.frames.filter { $0.title.localizedCaseInsensitiveContains(trimmed) }
            guard !matchingFrames.isEmpty else { return nil }
            return WhiteboardFrameCatalogGroup(id: group.id, title: group.title, frames: matchingFrames)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Frame aus Whiteboard einbinden").font(.headline)
            Text("Änderungen an eingebundenen Frames und ihren Elementen werden live auf alle Whiteboards synchronisiert.")
                .font(.caption)
                .foregroundStyle(.secondary)

            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Whiteboard oder Frame suchen…", text: $query)
                    .textFieldStyle(.plain)
                if !query.isEmpty {
                    Button { query = "" } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.plain)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(7)
            .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 7))

            if filteredGroups.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "rectangle.dashed")
                        .font(.title2)
                        .foregroundStyle(.secondary)
                    Text(groups.isEmpty
                         ? "Keine Frames in anderen Whiteboards vorhanden."
                         : "Keine passenden Frames gefunden.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, minHeight: 200)
            } else {
                List {
                    ForEach(filteredGroups) { group in
                        Section(group.title) {
                            ForEach(group.frames) { item in
                                Button {
                                    onSelect(group.id, item.id)
                                } label: {
                                    HStack(spacing: 10) {
                                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                                            .fill(Color(hex: item.colorHex))
                                            .frame(width: 20, height: 16)
                                            .overlay(
                                                RoundedRectangle(cornerRadius: 4, style: .continuous)
                                                    .stroke(Color.primary.opacity(0.2), lineWidth: 0.75)
                                            )
                                        Text(item.title)
                                            .lineLimit(1)
                                            .foregroundStyle(item.isAlreadyReferenced ? .secondary : .primary)
                                        Spacer()
                                        if item.isAlreadyReferenced {
                                            Label("Bereits eingebunden", systemImage: "checkmark.circle.fill")
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                        } else {
                                            Text("\(item.childCount) \(item.childCount == 1 ? "Element" : "Elemente")")
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                        }
                                    }
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .disabled(item.isAlreadyReferenced)
                            }
                        }
                    }
                }
                .frame(height: 240)
                .border(Color.secondary.opacity(0.2))
            }

            HStack {
                Spacer()
                Button("Abbrechen", role: .cancel, action: onCancel)
                    .keyboardShortcut(.cancelAction)
            }
        }
        .padding(20)
        .frame(width: 440)
    }
}

/// The whiteboard editing surface for a diagram note.
struct WhiteboardView: View {
    @Bindable var note: Note
    /// Re-embeds the note when the diagram's text summary changes (search/RAG).
    var onContentChanged: () -> Void = {}
    /// Opens the KI-Recherche for this whiteboard, supplying the diagram as text
    /// context and a handler that inserts an answer as a node.
    var onOpenAssistant: ((_ context: @escaping () -> String, _ onInsertNode: @escaping (String) -> Void) -> Void)?
    /// Opens/focuses another whiteboard (e.g. "Jump to source" from a linked frame).
    var onRevealWhiteboard: ((UUID) -> Void)?

    @Environment(\.modelContext) private var modelContext
    @Environment(AppearanceSettings.self) private var appearance
    @Environment(AISettings.self) private var aiSettings
    @Environment(MiroExportService.self) private var miroExport
    @Environment(GoogleDocService.self) private var googleDocs
    @StateObject private var model: WhiteboardModel
    @State private var colorTarget: ColorTarget?
    @State private var paletteShape: NodeShape?
    @State private var paletteOpenedByHotkey = false
    @State private var exportBusy = false
    @State private var exportAlert: ExportAlert?
    @State private var exportRequest: ExportRequest?
    @State private var exportError: MiroExportErrorState?
    @State private var showEmbedPrompt = false
    @State private var embedURLInput = ""
    @State private var showFramePicker = false
    @State private var isEditingTitle = false
    @State private var titleDraft = ""
    @State private var isHoveringTitle = false
    @FocusState private var titleFieldFocused: Bool

    init(note: Note,
         onContentChanged: @escaping () -> Void = {},
         onOpenAssistant: ((_ context: @escaping () -> String, _ onInsertNode: @escaping (String) -> Void) -> Void)? = nil,
         onRevealWhiteboard: ((UUID) -> Void)? = nil) {
        self.note = note
        self.onContentChanged = onContentChanged
        self.onOpenAssistant = onOpenAssistant
        self.onRevealWhiteboard = onRevealWhiteboard
        _model = StateObject(wrappedValue: WhiteboardModel(note: note))
    }

    var body: some View {
        VStack(spacing: 0) {
            titleBar
            Divider()
            toolbar
            Divider()
            canvas
        }
        .onAppear {
            model.modelContext = modelContext
            model.onContentChanged = onContentChanged
        }
        .onChange(of: note.diagramData) { _, _ in model.reloadFromModel() }
        .onChange(of: model.pendingStickyColorSelection) { _, pending in
            if pending {
                model.pendingStickyColorSelection = false
                paletteOpenedByHotkey = true
                paletteShape = .stickyNote
            }
        }
        .onChange(of: paletteShape) { _, newValue in
            if newValue == nil {
                paletteOpenedByHotkey = false
                if model.editingNodeID == nil {
                    model.focusCanvasIfKey()
                }
            }
        }
        .alert(exportAlert?.title ?? "", isPresented: Binding(
            get: { exportAlert != nil },
            set: { if !$0 { exportAlert = nil } }
        )) {
            Button("OK", role: .cancel) { exportAlert = nil }
        } message: {
            Text(exportAlert?.message ?? "")
        }
        .sheet(item: $exportRequest) { request in
            MiroBoardPickerSheet(
                service: miroExport,
                noteID: note.id,
                scope: request.scope,
                diagram: request.diagram,
                defaultBoard: MiroCredentials.boardRef,
                onCancel: { exportRequest = nil },
                onExport: { boardRef, resumeFrom in
                    exportRequest = nil
                    runExport(request.diagram, scope: request.scope, to: boardRef, resumeFrom: resumeFrom)
                }
            )
        }
        .sheet(item: $exportError) { state in
            MiroExportErrorSheet(
                state: state,
                onDismiss: { exportError = nil },
                onResume: { checkpoint in
                    exportError = nil
                    runExport(state.diagram, scope: state.scope, to: state.boardRef, resumeFrom: checkpoint)
                }
            )
        }
        .alert("Embed Google document", isPresented: $showEmbedPrompt) {
            TextField("docs.google.com/…", text: $embedURLInput)
            Button("Embed") { embedGoogleDoc() }
            Button("Cancel", role: .cancel) { embedURLInput = "" }
        } message: {
            Text("URL of a Google Doc or Sheet. Requires being connected to Google under “Integrations” in Settings.")
        }
        .sheet(isPresented: $showFramePicker) {
            FrameReferencePickerSheet(
                groups: model.availableFramesToReference(),
                onCancel: { showFramePicker = false },
                onSelect: { sourceWhiteboardID, sourceFrameID in
                    showFramePicker = false
                    model.addFrameReference(sourceWhiteboardID: sourceWhiteboardID, sourceFrameID: sourceFrameID)
                    model.focusCanvasIfKey()
                }
            )
        }
    }

    private func jumpToSource(whiteboardID: UUID, frameID: UUID) {
        onRevealWhiteboard?(whiteboardID)
        DispatchQueue.main.async {
            WhiteboardReferenceSync.postFocusFrame(whiteboardID: whiteboardID, frameID: frameID)
        }
    }

    // MARK: - Google-Doc embeds

    private func embedGoogleDoc() {
        let url = embedURLInput.trimmingCharacters(in: .whitespacesAndNewlines)
        embedURLInput = ""
        guard GoogleDocRef.parse(url) != nil else {
            exportAlert = ExportAlert(title: "Invalid URL", message: "Please provide a valid Google Docs or Sheets URL.")
            return
        }
        guard googleDocs.isConnected else {
            exportAlert = ExportAlert(title: "Not connected to Google", message: "Please connect to Google under “Integrations” in Settings first.")
            return
        }
        let id = model.addEmbed(url: url, title: nil, text: nil)
        fetchEmbedContent(id, url: url)
    }

    private func refreshEmbed(_ id: UUID) {
        guard let url = model.diagram.node(id)?.embedURL else { return }
        fetchEmbedContent(id, url: url)
    }

    private func fetchEmbedContent(_ id: UUID, url: String) {
        Task {
            do {
                if let result = try await googleDocs.fetch(url) {
                    model.updateEmbed(id, title: result.title, text: result.text)
                }
            } catch {
                exportAlert = ExportAlert(title: "Could not load document", message: error.localizedDescription)
            }
        }
    }

    private func openEmbedInBrowser(_ id: UUID) {
        guard let urlString = model.diagram.node(id)?.embedURL, let url = URL(string: urlString) else { return }
        NSWorkspace.shared.open(url)
    }

    // MARK: - KI-Recherche

    private func openAssistant() {
        onOpenAssistant?(
            { [weak model] in model?.describeDiagram() ?? "" },
            { [weak model] text in model?.addTextNode(text) }
        )
    }

    // MARK: - Miro export

    /// The whole diagram.
    private var fullDiagram: Diagram { model.diagram }

    /// Only the selected nodes plus the edges wholly between them.
    private var selectionDiagram: Diagram {
        let nodes = model.diagram.nodes.filter { model.selectedNodes.contains($0.id) }
        let ids = Set(nodes.map(\.id))
        let edges = model.diagram.edges.filter { ids.contains($0.from) && ids.contains($0.to) }
        return Diagram(nodes: nodes, edges: edges)
    }

    /// Opens a file picker and inserts the chosen image into the whiteboard.
    private func importImage() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [.image]
        panel.prompt = String(localized: "Insert")
        guard panel.runModal() == .OK, let url = panel.url,
              let image = NSImage(contentsOf: url),
              let (data, size) = WhiteboardImage.normalized(image) else { return }
        model.addImage(data, pixelSize: size)
    }

    /// Validates and opens the board picker for the chosen scope.
    private func beginExport(_ scope: MiroExportScope) {
        guard miroExport.isConnected else {
            exportAlert = ExportAlert(
                title: String(localized: "Not connected to Miro"),
                message: String(localized: "Please connect to Miro under “Integrations” in Settings first.")
            )
            return
        }
        let diagram = scope == .all ? fullDiagram : selectionDiagram
        guard !diagram.nodes.isEmpty else {
            exportAlert = ExportAlert(
                title: String(localized: "Nothing to export"),
                message: String(localized: "There are no elements.")
            )
            return
        }
        exportRequest = ExportRequest(scope: scope, diagram: diagram)
    }

    private func runExport(
        _ diagram: Diagram,
        scope: MiroExportScope,
        to boardRef: String,
        resumeFrom checkpoint: MiroExportCheckpoint? = nil
    ) {
        exportBusy = true
        Task {
            defer { exportBusy = false }
            do {
                try await miroExport.export(
                    diagram,
                    noteID: note.id,
                    scope: scope,
                    to: boardRef,
                    resumeFrom: checkpoint
                )
                exportAlert = ExportAlert(
                    title: String(localized: "Export complete"),
                    message: String(localized: "\(diagram.nodes.count) element(s) and \(diagram.edges.count) connection(s) were created in Miro.")
                )
            } catch {
                let savedCheckpoint = miroExport.checkpoint(noteID: note.id, boardRef: boardRef, scope: scope)
                exportError = MiroExportErrorState(
                    message: error.localizedDescription,
                    htmlBody: (error as? MiroError)?.htmlBody,
                    diagram: diagram,
                    scope: scope,
                    boardRef: boardRef,
                    checkpoint: savedCheckpoint
                )
            }
        }
    }

    // MARK: - Title bar

    private var titleBar: some View {
        HStack(spacing: 6) {
            if isEditingTitle {
                TextField(String(localized: "Untitled whiteboard"), text: $titleDraft)
                    .textFieldStyle(.plain)
                    .font(.system(size: 16, weight: .semibold))
                    .focused($titleFieldFocused)
                    .onSubmit { commitTitleEdit() }
                    .onExitCommand { cancelTitleEdit() }
                    .onChange(of: titleFieldFocused) { wasFocused, isFocused in
                        if wasFocused && !isFocused && isEditingTitle {
                            commitTitleEdit()
                        }
                    }
            } else {
                HStack(spacing: 6) {
                    Text(note.whiteboardTitle ?? String(localized: "Untitled whiteboard"))
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(note.whiteboardTitle == nil ? .secondary : .primary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    if isHoveringTitle {
                        Image(systemName: "pencil")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.secondary)
                    }
                }
                .contentShape(Rectangle())
                .onHover { isHoveringTitle = $0 }
                .onTapGesture { beginTitleEdit() }
                .help("Rename whiteboard")
                Spacer(minLength: 0)
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 8)
        .padding(.bottom, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(WindowDragHandle())
        .background(.ultraThinMaterial)
    }

    private func beginTitleEdit() {
        titleDraft = note.title
        isEditingTitle = true
        DispatchQueue.main.async {
            titleFieldFocused = true
        }
    }

    private func commitTitleEdit() {
        guard isEditingTitle else { return }
        isEditingTitle = false
        titleFieldFocused = false
        model.updateTitle(titleDraft)
    }

    private func cancelTitleEdit() {
        isEditingTitle = false
        titleFieldFocused = false
        titleDraft = note.title
    }

    // MARK: - Toolbar

    private var toolbar: some View {
        HStack(spacing: 10) {
            ForEach(NodeShape.paletteCases) { shape in
                Button {
                    model.cancelStickyPlacement()
                    paletteOpenedByHotkey = false
                    paletteShape = shape
                } label: {
                    Label(shape.title, systemImage: shape.systemImage)
                        .foregroundStyle(shape == .stickyNote && model.isPlacingStickyNote ? Color.accentColor : .primary)
                }
                .help(shape == .stickyNote
                      ? "Add Sticky Note – choose color (or press N on empty canvas)"
                      : "Add \(shape.title) – choose color")
            }
            Button { importImage() } label: { Label("Image", systemImage: "photo") }
                .help("Insert image (or paste from the clipboard with ⌘V)")
            Button { model.addFrame() } label: { Label("Frame", systemImage: "rectangle.dashed") }
                .help("Add frame (title + container)")
            Button { showFramePicker = true } label: { Label("Link Frame", systemImage: "link.badge.plus") }
                .help("Frame aus anderem Whiteboard einbinden")
            Button { showEmbedPrompt = true } label: { Label("Google Doc", systemImage: "doc.richtext") }
                .help("Embed Google Doc/Sheet")

            Divider().frame(height: 14)

            Button {
                colorTarget = nil
                model.undo()
            } label: { Image(systemName: "arrow.uturn.backward") }
            .disabled(!model.canUndo)
            .help("Undo (⌘Z)")
            Button {
                colorTarget = nil
                model.redo()
            } label: { Image(systemName: "arrow.uturn.forward") }
            .disabled(!model.canRedo)
            .help("Redo (⌘⇧Z)")

            Divider().frame(height: 14)

            Button { model.zoomStep(1 / 1.2) } label: { Image(systemName: "minus.magnifyingglass") }
                .help("Zoom out")
            Text("\(Int(model.magnification * 100)) %")
                .font(.caption.monospacedDigit())
                .frame(width: 42)
            Button { model.zoomStep(1.2) } label: { Image(systemName: "plus.magnifyingglass") }
                .help("Zoom in")
            Button { model.fitToContent() } label: { Image(systemName: "arrow.up.left.and.arrow.down.right") }
                .help("Fit")

            Divider().frame(height: 14)

            Menu {
                Button("To Miro: All") { beginExport(.all) }
                Button("To Miro: Selection") { beginExport(.selection) }
                    .disabled(model.selectedNodes.isEmpty)
            } label: {
                if exportBusy { ProgressView().controlSize(.small) }
                else { Image(systemName: "square.and.arrow.up") }
            }
            .menuIndicator(.hidden)
            .disabled(exportBusy)
            .help("Export to Miro")

            if aiSettings.isEnabled, onOpenAssistant != nil {
                Button { openAssistant() } label: { Image(systemName: "sparkles") }
                    .help("AI research about this whiteboard")
            }

            Spacer()

            if !model.selectedNodes.isEmpty {
                Button { colorTarget = .nodes } label: { Image(systemName: "paintpalette") }
                    .help("Fill color")
                Menu {
                    Button { colorTarget = .nodeBorders } label: { Label("Border color…", systemImage: "paintpalette") }
                    Picker("Thickness", selection: Binding(
                        get: { firstSelectedNode?.resolvedBorderWidth ?? 1 },
                        set: { model.setBorderWidthForSelectedNodes($0) }
                    )) {
                        Text("No border").tag(0.0)
                        Text("Thin").tag(1.0)
                        Text("Medium").tag(2.0)
                        Text("Thick").tag(4.0)
                    }
                } label: { Image(systemName: "square.dashed") }
                .help("Border (color & thickness)")
            }
            if !model.selectedEdges.isEmpty, let edge = firstSelectedEdge {
                Button { colorTarget = .edges } label: { Image(systemName: "paintpalette.fill") }
                    .help("Line color")
                Menu {
                    Picker("Arrow", selection: Binding(
                        get: { arrowMode(of: edge) },
                        set: { setArrowMode($0) }
                    )) {
                        Text("None").tag(ArrowMode.none)
                        Text("At start").tag(ArrowMode.start)
                        Text("At end").tag(ArrowMode.end)
                        Text("Both").tag(ArrowMode.both)
                    }
                } label: { Image(systemName: "arrow.left.and.right") }
                .help("Arrow position")
                Menu {
                    Picker("Style", selection: Binding(
                        get: { edge.isDashed }, set: { model.setDashedForSelectedEdges($0) }
                    )) {
                        Label("Solid", systemImage: "minus").tag(false)
                        Label("Dashed", systemImage: "line.dotted").tag(true)
                    }
                    Picker("Thickness", selection: Binding(
                        get: { edge.resolvedThickness }, set: { model.setThicknessForSelectedEdges($0) }
                    )) {
                        Text("Thin").tag(1.0)
                        Text("Medium").tag(2.0)
                        Text("Thick").tag(4.0)
                    }
                } label: { Image(systemName: "lineweight") }
                .help("Line style and thickness")
            }
            if model.canGroup {
                Button { model.groupSelection() } label: { Image(systemName: "square.on.square.dashed") }
                    .help("Group (⌘G)")
            }
            if model.canUngroup {
                Button { model.ungroupSelection() } label: { Image(systemName: "square.on.square.intersection.dashed") }
                    .help("Ungroup (⌘⇧G)")
            }
            if let id = model.singleNode, model.diagram.node(id)?.isEmbed == true {
                Button { openEmbedInBrowser(id) } label: { Image(systemName: "safari") }
                    .help("Open in browser")
                Button { refreshEmbed(id) } label: { Image(systemName: "arrow.clockwise") }
                    .help("Refresh content")
            }
            if model.hasSelection {
                Button(role: .destructive) { model.deleteSelection() } label: { Image(systemName: "trash") }
                    .help("Delete")
            }
        }
        .buttonStyle(.borderless)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity)
        .background(WindowDragHandle())
        .background(.ultraThinMaterial)
        .popover(item: $paletteShape, arrowEdge: .bottom) { shape in
            ShapePalettePopover(shape: shape) { hex in
                let fromHotkey = paletteOpenedByHotkey
                paletteOpenedByHotkey = false
                paletteShape = nil
                if shape == .stickyNote {
                    model.selectStickyColor(hex, enterPlacementMode: fromHotkey)
                } else {
                    model.addNode(shape, colorHex: hex)
                }
                if model.editingNodeID == nil {
                    model.focusCanvasIfKey()
                }
            }
        }
    }

    // MARK: - Canvas

    private var canvas: some View {
        DiagramScrollView(
            model: model,
            noteColorHex: note.colorHex,
            fontSize: baseFontSize,
            onRequestNodeColor: { colorTarget = .nodes },
            onJumpToSource: { whiteboardID, frameID in
                jumpToSource(whiteboardID: whiteboardID, frameID: frameID)
            }
        )
            .overlay(alignment: .top) { placementHintOverlay }
            .overlay(alignment: .bottomTrailing) { minimapOverlay }
            .background(clipboardShortcuts)
            .focusable()
            .onDeleteCommand { model.deleteSelection() }
            .popover(item: $colorTarget, arrowEdge: .top) { target in
                NodeColorPopover(hex: colorBinding(for: target))
            }
            .onChange(of: colorTarget) { _, newValue in
                if newValue != nil {
                    model.beginColorEdit()
                } else {
                    model.endColorEdit()
                }
            }
    }

    private func colorBinding(for target: ColorTarget) -> Binding<String> {
        switch target {
        case .nodes:
            return Binding(
                get: { model.selectedNodes.compactMap { model.diagram.node($0)?.colorHex }.first ?? "#FFFFFF" },
                set: { model.setColorForSelectedNodes($0) }
            )
        case .nodeBorders:
            return Binding(
                get: { model.selectedNodes.compactMap { model.diagram.node($0)?.borderColorHex }.first ?? "#333333" },
                set: { model.setBorderColorForSelectedNodes($0) }
            )
        case .edges:
            return Binding(
                get: { model.selectedEdges.compactMap { id in model.diagram.edges.first { $0.id == id }?.colorHex }.first ?? "#333333" },
                set: { model.setColorForSelectedEdges($0) }
            )
        }
    }

    // MARK: - Edge arrow controls

    private var firstSelectedNode: DiagramNode? {
        model.diagram.nodes.first { model.selectedNodes.contains($0.id) }
    }
    private var firstSelectedEdge: DiagramEdge? {
        model.diagram.edges.first { model.selectedEdges.contains($0.id) }
    }
    private func arrowMode(of edge: DiagramEdge) -> ArrowMode {
        switch (edge.hasStartArrow, edge.hasArrow) {
        case (false, false): return .none
        case (true, false): return .start
        case (false, true): return .end
        case (true, true): return .both
        }
    }
    private func setArrowMode(_ mode: ArrowMode) {
        switch mode {
        case .none: model.setArrows(atStart: false, atEnd: false)
        case .start: model.setArrows(atStart: true, atEnd: false)
        case .end: model.setArrows(atStart: false, atEnd: true)
        case .both: model.setArrows(atStart: true, atEnd: true)
        }
    }

    @ViewBuilder
    private var placementHintOverlay: some View {
        if model.isPlacingStickyNote {
            Text("Click anywhere to place sticky note · Esc to cancel")
                .font(.caption.weight(.medium))
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(.ultraThinMaterial, in: Capsule())
                .overlay(Capsule().stroke(Color.primary.opacity(0.12), lineWidth: 1))
                .padding(.top, 10)
                .allowsHitTesting(false)
                .transition(.opacity)
        }
    }

    @ViewBuilder
    private var minimapOverlay: some View {
        if let content = model.contentBounds(), model.visibleRect.width > 0 {
            let visible = model.visibleRect
            if content.width > visible.width + 1 || content.height > visible.height + 1 {
                MinimapView(
                    world: content.union(visible).insetBy(dx: -24, dy: -24),
                    nodes: model.diagram.nodes,
                    viewport: visible
                )
                .padding(.trailing, 10)
                .padding(.bottom, 46)
            }
        }
    }

    private var clipboardShortcuts: some View {
        ZStack {
            Button("") { model.copySelection() }.keyboardShortcut("c", modifiers: .command)
            Button("") { model.cutSelection() }.keyboardShortcut("x", modifiers: .command)
            Button("") { model.pasteClipboard() }.keyboardShortcut("v", modifiers: .command)
            Button("") { model.groupSelection() }.keyboardShortcut("g", modifiers: .command)
            Button("") { model.ungroupSelection() }.keyboardShortcut("g", modifiers: [.command, .shift])
        }
        .opacity(0)
        .allowsHitTesting(false)
        .disabled(model.editingNodeID != nil)
    }

    private var baseFontSize: CGFloat { CGFloat(appearance.fontSize) }
}

/// Arrowhead placement on an edge.
private enum ArrowMode: Hashable { case none, start, end, both }

// MARK: - AppKit scroll view (owns zoom + pan)

/// Hosts the diagram in an `NSScrollView` with magnification: the mouse wheel
/// zooms (centred on the cursor), the trackpad and scrollers pan, and pinch
/// zooms. All of it is scoped to this view — nothing else in the app is touched.
private struct DiagramScrollView: NSViewRepresentable {
    let model: WhiteboardModel
    let noteColorHex: String
    let fontSize: CGFloat
    var onRequestNodeColor: () -> Void
    var onJumpToSource: (UUID, UUID) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(model: model) }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = ZoomingScrollView()
        scrollView.allowsMagnification = true
        scrollView.minMagnification = WhiteboardModel.minMagnification
        scrollView.maxMagnification = WhiteboardModel.maxMagnification
        scrollView.hasHorizontalScroller = true
        scrollView.hasVerticalScroller = true
        scrollView.scrollerStyle = .overlay
        scrollView.drawsBackground = false
        scrollView.contentView.postsBoundsChangedNotifications = true

        let canvas = DiagramCanvasView(rootView: content)
        canvas.model = model
        let request = onRequestNodeColor
        canvas.requestColor = { request() }
        canvas.onJumpToSource = onJumpToSource
        canvas.frame = CGRect(origin: .zero, size: model.documentSize)
        scrollView.documentView = canvas

        model.scrollView = scrollView
        model.canvasView = canvas
        context.coordinator.scrollView = scrollView
        NotificationCenter.default.addObserver(
            context.coordinator, selector: #selector(Coordinator.viewChanged),
            name: NSView.boundsDidChangeNotification, object: scrollView.contentView)
        NotificationCenter.default.addObserver(
            context.coordinator, selector: #selector(Coordinator.viewChanged),
            name: NSScrollView.didEndLiveMagnifyNotification, object: scrollView)

        // Centre the document once laid out.
        Task { @MainActor in
            let origin = NSPoint(x: (model.documentSize.width - scrollView.contentView.bounds.width) / 2,
                                 y: (model.documentSize.height - scrollView.contentView.bounds.height) / 2)
            scrollView.contentView.scroll(to: origin)
            scrollView.reflectScrolledClipView(scrollView.contentView)
            model.syncFromScrollView()
        }
        return scrollView
    }

    func updateNSView(_ nsView: NSScrollView, context: Context) {
        guard let canvas = nsView.documentView as? DiagramCanvasView else { return }
        canvas.onJumpToSource = onJumpToSource
        // Grow (or shrink) the canvas to the content-driven document size.
        let size = model.documentSize
        if canvas.frame.size != size {
            canvas.frame = CGRect(origin: .zero, size: size)
        }
        canvas.update(rootView: content)
        if context.coordinator.lastPlacingStickyNote != model.isPlacingStickyNote {
            context.coordinator.lastPlacingStickyNote = model.isPlacingStickyNote
            nsView.window?.invalidateCursorRects(for: canvas)
        }
    }

    private var content: DiagramContent {
        DiagramContent(model: model, noteColorHex: noteColorHex, fontSize: fontSize)
    }

    @MainActor
    final class Coordinator: NSObject {
        let model: WhiteboardModel
        weak var scrollView: NSScrollView?
        var lastPlacingStickyNote = false
        init(model: WhiteboardModel) { self.model = model }

        deinit { NotificationCenter.default.removeObserver(self) }

        @objc func viewChanged() {
            model.syncFromScrollView()
        }
    }
}

/// Clip view that lets the viewport pan and zoom freely outside `[0, documentSize]`
/// instead of clamping back onto the document edges during zoom, and forwards
/// clicks outside the document frame to `documentView`.
final class WhiteboardClipView: NSClipView {
    override func constrainBoundsRect(_ proposedBounds: NSRect) -> NSRect {
        proposedBounds
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        if hit === self, let doc = documentView {
            return doc
        }
        return hit
    }
}

/// `NSScrollView` where the plain mouse wheel zooms (centred on the pointer) and
/// the trackpad/precise deltas scroll (pan) as usual. The document view lets the
/// wheel event bubble up to here, so zooming works over nodes too.
final class ZoomingScrollView: NSScrollView {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        let clip = WhiteboardClipView()
        clip.drawsBackground = false
        contentView = clip
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override func scrollWheel(with event: NSEvent) {
        if event.hasPreciseScrollingDeltas || event.phase != [] || event.momentumPhase != [] {
            super.scrollWheel(with: event) // trackpad → pan
            return
        }
        guard event.scrollingDeltaY != 0 else { return }
        let factor: CGFloat = event.scrollingDeltaY > 0 ? 1.1 : 1 / 1.1
        let newMag = min(max(magnification * factor, minMagnification), maxMagnification)
        guard newMag != magnification else { return }
        let point = contentView.convert(windowPoint(for: event), from: nil)
        setMagnification(newMag, centeredAt: point)
    }

    private func windowPoint(for event: NSEvent) -> NSPoint {
        if let eventWindow = event.window {
            if eventWindow === window || window == nil {
                return event.locationInWindow
            }
            return window!.convertPoint(fromScreen: eventWindow.convertPoint(toScreen: event.locationInWindow))
        }
        return window?.convertPoint(fromScreen: event.locationInWindow) ?? event.locationInWindow
    }
}

// MARK: - AppKit canvas (exact hit-testing)

/// The scroll view's document view. It hosts the SwiftUI diagram (display only)
/// and handles ALL mouse interaction itself, converting each event to exact
/// document coordinates — SwiftUI gestures inside a magnified scroll view are
/// imprecise, so we don't use them. The wheel is left to bubble to the scroll
/// view for zooming. Text-editing keyboard focus is driven programmatically.
final class DiagramCanvasView: NSView, NSMenuItemValidation {
    weak var model: WhiteboardModel?
    var requestColor: (() -> Void)?
    var onJumpToSource: ((UUID, UUID) -> Void)?
    /// Hook for displaying a node's context menu; overridable in tests.
    var presentContextMenu: (NSMenu, CGPoint, NSView) -> Void = { menu, point, view in
        menu.popUp(positioning: nil, at: point, in: view)
    }
    private let hosting: NSHostingView<DiagramContent>

    private enum Mode {
        case none
        case dragNodes
        case resize(UUID)
        case connect(UUID)
        case curve(UUID)
        case pan(grab: CGPoint)
        case rightPanPending(grab: CGPoint, startWindow: CGPoint)
        case rightPan(grab: CGPoint)
        case marquee(start: CGPoint)
    }
    private static let rightPanDragThreshold: CGFloat = 3
    private var mode: Mode = .none
    private var startDoc: CGPoint = .zero

    fileprivate init(rootView: DiagramContent) {
        hosting = NSHostingView(rootView: rootView)
        super.init(frame: .zero)
        hosting.autoresizingMask = [.width, .height]
        addSubview(hosting)
    }

    convenience init(model: WhiteboardModel, noteColorHex: String = "#FFFFFF", fontSize: CGFloat = 14) {
        self.init(rootView: DiagramContent(model: model, noteColorHex: noteColorHex, fontSize: fontSize))
        self.model = model
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func layout() { super.layout(); hosting.frame = bounds }
    fileprivate func update(rootView: DiagramContent) { hosting.rootView = rootView }

    override func resetCursorRects() {
        super.resetCursorRects()
        if model?.isPlacingStickyNote == true {
            addCursorRect(visibleRect, cursor: .crosshair)
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let noteWindow = window as? NoteWindow {
            noteWindow.whiteboardUndoHandler = model
        }
    }

    @objc func undo(_ sender: Any?) {
        model?.undo()
    }

    @objc func redo(_ sender: Any?) {
        model?.redo()
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        guard let model else { return false }
        switch menuItem.action {
        case Selector(("undo:")):
            return model.canUndo
        case Selector(("redo:")):
            return model.canRedo
        default:
            return true
        }
    }

    override func keyDown(with event: NSEvent) {
        guard let model else { super.keyDown(with: event); return }
        switch event.keyCode {
        case 53: // Escape → cancel sticky note placement
            if model.isPlacingStickyNote {
                model.cancelStickyPlacement()
                return
            }
        case 48: // Tab → duplicate the single selected figure to the right
            if let id = model.singleNode {
                model.duplicate(id)
                window?.makeFirstResponder(self)
                return
            }
        case 51, 117: // delete / forward-delete → remove selection
            if model.hasSelection { model.deleteSelection(); return }
        default:
            break
        }
        // Pressing `n` on an empty selection triggers sticky note placement.
        if isStickyHotkey(event), !model.hasSelection, model.editingNodeID == nil, model.interactingNodeID == nil {
            model.triggerStickyHotkey()
            return
        }
        // Typing on a single selected (not-yet-editing) figure starts editing,
        // replacing any existing text with the typed character.
        if model.editingNodeID == nil, let id = model.singleNode,
           let node = model.diagram.node(id), !node.isImage, isTextInput(event) {
            model.beginTypeToEdit(id, initialText: event.characters ?? "")
            return
        }
        super.keyDown(with: event)
    }

    private func isStickyHotkey(_ event: NSEvent) -> Bool {
        event.modifierFlags.intersection([.command, .control, .option]).isEmpty
            && event.charactersIgnoringModifiers?.lowercased() == "n"
    }

    private func isTextInput(_ event: NSEvent) -> Bool {
        guard event.modifierFlags.intersection([.command, .control]).isEmpty,
              let scalar = event.characters?.unicodeScalars.first else { return false }
        return scalar.value >= 0x20 && scalar.value != 0x7F // printable, not delete
    }

    private var isRightPanActive: Bool {
        switch mode {
        case .rightPanPending, .rightPan: return true
        default: return false
        }
    }

    private func isRightMouseEvent(_ event: NSEvent?) -> Bool {
        switch event?.type {
        case .rightMouseDown, .rightMouseDragged, .rightMouseUp: return true
        default: return false
        }
    }

    // We own all mouse events — except left-clicks inside the node currently
    // being edited or an active embed, where clicks pass through to the text
    // field or WebView. Right-clicks are always handled here so right-drag
    // panning works anywhere on the board.
    override func hitTest(_ point: NSPoint) -> NSView? {
        if isRightPanActive || isRightMouseEvent(NSApp.currentEvent) {
            return self
        }
        if let model, let id = model.editingNodeID ?? model.interactingNodeID,
           let node = model.diagram.node(id) {
            let local = convert(point, from: superview) // clip-view → document coords
            if node.frame.insetBy(dx: -6, dy: -6).contains(local) {
                return super.hitTest(point)
            }
        }
        return self
    }

    override func mouseDown(with event: NSEvent) {
        guard let model, case .none = mode else { return }
        let p = convert(event.locationInWindow, from: nil)
        startDoc = p
        model.endEditing()
        model.endInteracting() // any click outside an active embed deactivates it
        // Own keyboard focus so typing / Tab act on the selection (a live text
        // editor re-grabs focus for itself right after this).
        window?.makeFirstResponder(self)

        let shift = event.modifierFlags.contains(.shift)
        let command = event.modifierFlags.contains(.command)

        if model.isPlacingStickyNote, !shift, !command {
            model.placeStickyNote(at: p)
            mode = .none
            return
        }

        if event.clickCount >= 2, !shift, !command, let id = model.hitTestNode(at: p) {
            if model.diagram.node(id)?.isEmbed == true { model.beginInteracting(id) }
            else { model.beginEditing(id) }
            mode = .none; return
        }
        // Shift-drag rubber band to select several elements.
        if shift {
            model.marquee = CGRect(origin: p, size: .zero)
            mode = .marquee(start: p)
            return
        }
        // Cmd-click toggles an element in/out of the selection.
        if command {
            if let id = model.hitTestNode(at: p) { model.toggleNodeIncludingGroup(id) }
            else if let eid = model.hitTestEdge(at: p) { model.toggleEdge(eid) }
            mode = .none
            return
        }
        // Handles are only offered for a single selected node/edge.
        if let sel = model.singleNode, let node = model.diagram.node(sel) {
            if model.resizeHandleRect(for: node).contains(p) {
                model.beginResize(sel); mode = .resize(sel); return
            }
            if model.connectionHandleRect(for: node).contains(p) {
                model.updateDraft(from: sel, at: p); mode = .connect(sel); return
            }
        }
        if let eid = model.singleEdge,
           let g = model.diagram.edges.first(where: { $0.id == eid }).flatMap({ model.edgeGeometry($0) }),
           model.curveHandleRect(at: g.handle).contains(p) {
            model.beginEdgeCurve(eid); mode = .curve(eid); return
        }
        if let id = model.hitTestNode(at: p) {
            if !model.isNodeSelected(id) { model.selectNodeIncludingGroup(id) }
            model.beginGroupDrag(); mode = .dragNodes; return
        }
        if let eid = model.hitTestEdge(at: p) {
            model.selectOnly(edge: eid); mode = .none; return
        }
        model.clearSelection(); mode = .pan(grab: p)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let model else { return }
        let p = convert(event.locationInWindow, from: nil)
        let t = CGSize(width: p.x - startDoc.x, height: p.y - startDoc.y)
        switch mode {
        case .dragNodes: model.groupDrag(translation: t)
        case .resize(let id): model.resize(id, translation: t)
        case .curve(let id): model.dragEdgeCurve(id, translation: t)
        case .connect(let id): model.updateDraft(from: id, at: p)
        case .marquee(let start):
            model.marquee = CGRect(x: min(start.x, p.x), y: min(start.y, p.y),
                                   width: abs(p.x - start.x), height: abs(p.y - start.y))
        case .pan(let grab):
            pan(from: grab, to: p)
        case .rightPanPending, .rightPan, .none: break
        }
    }

    override func mouseUp(with event: NSEvent) {
        guard let model else {
            if !isRightPanActive { mode = .none }
            return
        }
        let p = convert(event.locationInWindow, from: nil)
        switch mode {
        case .dragNodes: model.endGroupDrag(); mode = .none
        case .resize(let id): model.endResize(id); mode = .none
        case .curve(let id): model.endEdgeCurve(id); mode = .none
        case .connect: model.finishDraft(at: p); mode = .none
        case .marquee: model.finishMarquee(); mode = .none
        case .pan, .none: mode = .none
        case .rightPanPending, .rightPan: break
        }
    }

    override func rightMouseDown(with event: NSEvent) {
        guard model != nil, case .none = mode else { return }
        let p = convert(event.locationInWindow, from: nil)
        mode = .rightPanPending(grab: p, startWindow: event.locationInWindow)
    }

    override func rightMouseDragged(with event: NSEvent) {
        guard model != nil else { return }
        let p = convert(event.locationInWindow, from: nil)
        switch mode {
        case .rightPanPending(let grab, let startWindow):
            let w = event.locationInWindow
            guard hypot(w.x - startWindow.x, w.y - startWindow.y) >= Self.rightPanDragThreshold else { return }
            mode = .rightPan(grab: grab)
            NSCursor.closedHand.set()
            pan(from: grab, to: p)
        case .rightPan(let grab):
            pan(from: grab, to: p)
        default:
            break
        }
    }

    override func rightMouseUp(with event: NSEvent) {
        switch mode {
        case .rightPan:
            mode = .none
            NSCursor.arrow.set()
        case .rightPanPending:
            mode = .none
            guard let model else { return }
            let p = convert(event.locationInWindow, from: nil)
            guard let id = model.hitTestNode(at: p) else { return }
            model.endEditing()
            model.endInteracting()
            window?.makeFirstResponder(self)
            if !model.isNodeSelected(id) { model.selectNodeIncludingGroup(id) }
            showContextMenu(for: id, at: p)
        default:
            break
        }
    }

    private func pan(from grab: CGPoint, to point: CGPoint) {
        guard let model, let scrollView = enclosingScrollView else { return }
        let origin = scrollView.contentView.bounds.origin
        scrollView.contentView.scroll(to: NSPoint(x: origin.x + (grab.x - point.x),
                                                  y: origin.y + (grab.y - point.y)))
        scrollView.reflectScrolledClipView(scrollView.contentView)
        model.syncFromScrollView()
    }

    private final class JumpTarget: NSObject {
        let whiteboardID: UUID
        let frameID: UUID
        init(whiteboardID: UUID, frameID: UUID) {
            self.whiteboardID = whiteboardID
            self.frameID = frameID
        }
    }

    private func showContextMenu(for id: UUID, at point: CGPoint) {
        guard let model else { return }
        let menu = NSMenu()
        let edit = NSMenuItem(title: "Text bearbeiten", action: #selector(ctxEdit), keyEquivalent: "")
        edit.target = self; edit.representedObject = id
        let color = NSMenuItem(title: String(localized: "Color…"), action: #selector(ctxColor), keyEquivalent: "")
        color.target = self; color.representedObject = id
        menu.addItem(edit); menu.addItem(color)

        if let refInfo = model.referenceIndex.byFrameID[id] {
            menu.addItem(.separator())
            let jump = NSMenuItem(title: "Zur Quelle springen", action: #selector(ctxJumpToSource), keyEquivalent: "")
            jump.target = self
            jump.representedObject = JumpTarget(
                whiteboardID: refInfo.reference.sourceWhiteboardID,
                frameID: refInfo.reference.sourceFrameID
            )
            menu.addItem(jump)

            let copyRef = NSMenuItem(title: "Als Referenz kopieren", action: #selector(ctxCopyFrameReference), keyEquivalent: "")
            copyRef.target = self; copyRef.representedObject = id
            menu.addItem(copyRef)

            let detach = NSMenuItem(title: "Entkoppeln (lokale Kopie)", action: #selector(ctxDetachFrameReference), keyEquivalent: "")
            detach.target = self; detach.representedObject = id
            menu.addItem(detach)

            menu.addItem(.separator())
            let removeRef = NSMenuItem(title: "Referenz entfernen", action: #selector(ctxDelete), keyEquivalent: "")
            removeRef.target = self; removeRef.representedObject = id
            menu.addItem(removeRef)
            presentContextMenu(menu, point, self)
            return
        }

        if model.diagram.node(id)?.isFrame == true {
            menu.addItem(.separator())
            if let refInfo = model.referenceIndex.reference(forNode: id) {
                let jump = NSMenuItem(title: "Zur Quelle springen", action: #selector(ctxJumpToSource), keyEquivalent: "")
                jump.target = self
                jump.representedObject = JumpTarget(
                    whiteboardID: refInfo.reference.sourceWhiteboardID,
                    frameID: id
                )
                menu.addItem(jump)
            }
            let copyRef = NSMenuItem(title: "Als Referenz kopieren", action: #selector(ctxCopyFrameReference), keyEquivalent: "")
            copyRef.target = self; copyRef.representedObject = id
            menu.addItem(copyRef)
        } else if let refInfo = model.referenceIndex.reference(forNode: id) {
            menu.addItem(.separator())
            let jump = NSMenuItem(title: "Zur Quelle springen", action: #selector(ctxJumpToSource), keyEquivalent: "")
            jump.target = self
            jump.representedObject = JumpTarget(
                whiteboardID: refInfo.reference.sourceWhiteboardID,
                frameID: refInfo.reference.sourceFrameID
            )
            menu.addItem(jump)
        }

        menu.addItem(.separator())
        if model.canGroup {
            let group = NSMenuItem(title: String(localized: "Group selection"), action: #selector(ctxGroup), keyEquivalent: "")
            group.target = self; menu.addItem(group)
        }
        if model.canUngroup {
            let ungroup = NSMenuItem(title: "Gruppierung aufheben", action: #selector(ctxUngroup), keyEquivalent: "")
            ungroup.target = self; menu.addItem(ungroup)
        }
        if model.canGroup || model.canUngroup { menu.addItem(.separator()) }
        let delete = NSMenuItem(title: String(localized: "Delete"), action: #selector(ctxDelete), keyEquivalent: "")
        delete.target = self; delete.representedObject = id
        menu.addItem(delete)
        presentContextMenu(menu, point, self)
    }

    @objc private func ctxEdit(_ sender: NSMenuItem) {
        if let id = sender.representedObject as? UUID { model?.beginEditing(id) }
    }
    @objc private func ctxColor(_ sender: NSMenuItem) {
        requestColor?()
    }
    @objc private func ctxJumpToSource(_ sender: NSMenuItem) {
        if let target = sender.representedObject as? JumpTarget {
            onJumpToSource?(target.whiteboardID, target.frameID)
        }
    }
    @objc private func ctxCopyFrameReference(_ sender: NSMenuItem) {
        if let id = sender.representedObject as? UUID {
            model?.copyFrameReference(id)
        }
    }
    @objc private func ctxDetachFrameReference(_ sender: NSMenuItem) {
        if let id = sender.representedObject as? UUID {
            model?.detachFrameReference(id)
        }
    }
    @objc private func ctxDelete(_ sender: NSMenuItem) {
        if let id = sender.representedObject as? UUID {
            if model?.isNodeSelected(id) != true { model?.selectOnly(node: id) }
            model?.deleteSelection()
        }
    }
    @objc private func ctxGroup(_ sender: NSMenuItem) { model?.groupSelection() }
    @objc private func ctxUngroup(_ sender: NSMenuItem) { model?.ungroupSelection() }
}

// MARK: - SwiftUI diagram content (display only, document coordinates)

/// Renders the diagram in unscaled document coordinates. Display only — all
/// interaction is handled by `DiagramCanvasView`. Only the label `TextField`
/// is interactive (via programmatic focus).
private struct DiagramContent: View {
    @ObservedObject var model: WhiteboardModel
    let noteColorHex: String
    let fontSize: CGFloat

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color(hex: noteColorHex)
                .frame(width: model.documentSize.width, height: model.documentSize.height)
            // Frames render behind regular elements, ordered outer-to-inner.
            ForEach(model.diagram.orderedFrames) { node in frameVisual(node) }
            edgesLayer
            ForEach(model.diagram.nodes.filter { !$0.isFrame }) { node in nodeVisual(node) }
            groupOutlinesLayer
            handlesLayer
            guidesLayer
        }
        .frame(width: model.documentSize.width, height: model.documentSize.height, alignment: .topLeading)
    }

    /// A dashed box around each fully-selected group, so grouping is visible.
    private var groupOutlinesLayer: some View {
        Canvas { context, _ in
            let dash = 4 / max(model.magnification, 0.1)
            let lineWidth = 1 / max(model.magnification, 0.1)
            for rect in model.selectedGroupBounds() {
                let path = Path(roundedRect: rect, cornerRadius: 10)
                context.stroke(path, with: .color(.accentColor.opacity(0.7)),
                               style: StrokeStyle(lineWidth: lineWidth, dash: [dash, dash]))
            }
        }
        .frame(width: model.documentSize.width, height: model.documentSize.height)
        .allowsHitTesting(false)
    }

    /// Smart-alignment guide lines drawn while dragging (kept ~1px on screen by
    /// dividing the line width by the current magnification).
    private var guidesLayer: some View {
        Canvas { context, _ in
            let lineWidth = 1 / max(model.magnification, 0.1)
            let color = Color(red: 1.0, green: 0.2, blue: 0.5)
            for guide in model.guides {
                var path = Path()
                switch guide.axis {
                case .vertical:
                    path.move(to: CGPoint(x: guide.position, y: guide.start))
                    path.addLine(to: CGPoint(x: guide.position, y: guide.end))
                case .horizontal:
                    path.move(to: CGPoint(x: guide.start, y: guide.position))
                    path.addLine(to: CGPoint(x: guide.end, y: guide.position))
                }
                context.stroke(path, with: .color(color), lineWidth: lineWidth)
            }
        }
        .frame(width: model.documentSize.width, height: model.documentSize.height)
        .allowsHitTesting(false)
    }

    private var edgesLayer: some View {
        Canvas { context, _ in
            for edge in model.diagram.edges {
                guard let g = model.edgeGeometry(edge) else { continue }
                let selected = model.isEdgeSelected(edge.id)
                let width = max(0.5, selected ? edge.resolvedThickness + 1 : edge.resolvedThickness)
                let base = edge.colorHex.map { Color(hex: $0) } ?? edgeColor
                let color: Color = selected ? .accentColor : base
                let dash: [CGFloat] = edge.isDashed ? [6, 4] : []
                let headStyle = StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round)
                var line = Path(); line.move(to: g.a)
                if edge.isCurved { line.addQuadCurve(to: g.b, control: g.control) } else { line.addLine(to: g.b) }
                context.stroke(line, with: .color(color),
                               style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round, dash: dash))
                if edge.hasArrow {
                    let barbs = DiagramGeometry.arrowHead(at: g.b, from: edge.isCurved ? g.control : g.a, size: 12)
                    var head = Path(); head.move(to: barbs[0]); head.addLine(to: g.b); head.addLine(to: barbs[1])
                    context.stroke(head, with: .color(color), style: headStyle)
                }
                if edge.hasStartArrow {
                    let barbs = DiagramGeometry.arrowHead(at: g.a, from: edge.isCurved ? g.control : g.b, size: 12)
                    var head = Path(); head.move(to: barbs[0]); head.addLine(to: g.a); head.addLine(to: barbs[1])
                    context.stroke(head, with: .color(color), style: headStyle)
                }
            }
            if let draft = model.draft, let a = model.diagram.node(draft.from) {
                let pa = DiagramGeometry.borderPoint(of: a.frame, shape: a.nodeShape, towards: draft.current)
                var line = Path(); line.move(to: pa); line.addLine(to: draft.current)
                context.stroke(line, with: .color(.secondary), style: StrokeStyle(lineWidth: 2, dash: [6, 5]))
            }
        }
        .frame(width: model.documentSize.width, height: model.documentSize.height)
        .allowsHitTesting(false)
    }

    private var edgeColor: Color { Color.primary.opacity(0.55) }

    @ViewBuilder
    private func frameVisual(_ node: DiagramNode) -> some View {
        let selected = model.isNodeSelected(node.id)
        let border = node.borderColorHex.map { Color(hex: $0) } ?? Color.black.opacity(0.12)
        let borderWidth = CGFloat(node.resolvedBorderWidth)
        let titleColor = NoteColor.textColor(forHex: node.colorHex)
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color(hex: node.colorHex))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(border, lineWidth: borderWidth))
            if model.editingNodeID == node.id {
                NodeTextEditor(
                    text: Binding(
                        get: { model.diagram.node(node.id)?.text ?? "" },
                        set: { model.setText(node.id, $0) }
                    ),
                    fontSize: fontSize,
                    textColor: NSColor(titleColor),
                    onCommit: { model.endEditing() }
                )
                .frame(height: fontSize + 10)
                .padding(.horizontal, 8)
                .padding(.top, 5)
            } else {
                HStack(spacing: 6) {
                    Text(node.text.isEmpty ? "Frame" : node.text)
                        .font(.system(size: fontSize, weight: .semibold))
                        .foregroundStyle(node.text.isEmpty ? titleColor.opacity(0.4) : titleColor)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Spacer(minLength: 4)
                    if let refInfo = model.referenceIndex.byFrameID[node.id] {
                        HStack(spacing: 3) {
                            Image(systemName: "link")
                                .font(.system(size: max(9, fontSize * 0.7), weight: .semibold))
                            Text(refInfo.sourceWhiteboardTitle)
                                .font(.system(size: max(10, fontSize * 0.75), weight: .medium))
                                .lineLimit(1)
                                .truncationMode(.tail)
                        }
                        .foregroundStyle(titleColor.opacity(0.75))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(titleColor.opacity(0.08), in: Capsule())
                        .frame(maxWidth: max(60, node.width * 0.45), alignment: .trailing)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.top, 7)
            }
        }
        .frame(width: node.width, height: node.height, alignment: .topLeading)
        .overlay {
            if selected {
                RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Color.accentColor, lineWidth: 1.5)
            }
        }
        .offset(x: node.x, y: node.y)
    }

    @ViewBuilder
    private func nodeVisual(_ node: DiagramNode) -> some View {
        let selected = model.isNodeSelected(node.id)
        let textColor = node.nodeShape == .text
            ? Color(hex: node.colorHex)
            : NoteColor.textColor(forHex: node.colorHex)

        let textPadding: CGFloat = node.nodeShape == .stickyNote ? 10 : 4
        let resolvedFontSize = node.nodeShape == .stickyNote
            ? StickyNoteTextSizing.fontSize(
                for: node.text,
                in: CGSize(width: node.width, height: node.height),
                baseFontSize: fontSize
            )
            : fontSize

        ZStack {
            if node.isEmbed {
                embedBackground(node)
            } else if node.isImage {
                imageBackground(node)
            } else {
                shapeBackground(node)
                if model.editingNodeID == node.id {
                    NodeTextEditor(
                        text: Binding(
                            get: { model.diagram.node(node.id)?.text ?? "" },
                            set: { model.setText(node.id, $0) }
                        ),
                        fontSize: resolvedFontSize,
                        textColor: NSColor(textColor),
                        onCommit: { model.endEditing() }
                    )
                    .padding(node.nodeShape == .stickyNote ? 8 : 3)
                } else {
                    Text(node.text.isEmpty ? "…" : node.text)
                        .font(.system(size: resolvedFontSize))
                        .foregroundStyle(node.text.isEmpty ? textColor.opacity(0.4) : textColor)
                        .multilineTextAlignment(.center)
                        .minimumScaleFactor(node.nodeShape == .stickyNote ? 0.85 : 1)
                        .padding(textPadding)
                }
            }
        }
        .frame(width: node.width, height: node.height)
        .overlay {
            if selected {
                let radius: CGFloat = switch node.nodeShape {
                case .ellipse: node.height / 2
                case .stickyNote: 2
                case .rectangle, .text, .frame: 8
                }
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .stroke(Color.accentColor, lineWidth: 1.5)
            }
        }
        .offset(x: node.x, y: node.y)
    }

    @ViewBuilder
    private var handlesLayer: some View {
        // Connect/resize handles are only offered for a single selected node.
        if let id = model.singleNode, let node = model.diagram.node(id) {
            let cc = model.connectionHandleCenter(for: node)
            Circle()
                .fill(Color.accentColor)
                .overlay(Circle().stroke(.white, lineWidth: 1.5))
                .frame(width: 12, height: 12)
                .offset(x: cc.x - 6, y: cc.y - 6)
            let rc = model.resizeHandleCenter(for: node)
            RoundedRectangle(cornerRadius: 2)
                .fill(Color.accentColor)
                .overlay(RoundedRectangle(cornerRadius: 2).stroke(.white, lineWidth: 1.5))
                .frame(width: 11, height: 11)
                .offset(x: rc.x - 5.5, y: rc.y - 5.5)
        }
        if let id = model.singleEdge,
           let edge = model.diagram.edges.first(where: { $0.id == id }),
           let g = model.edgeGeometry(edge) {
            Circle()
                .fill(.white)
                .overlay(Circle().stroke(Color.accentColor, lineWidth: 2))
                .frame(width: 14, height: 14)
                .offset(x: g.handle.x - 7, y: g.handle.y - 7)
        }
        if let rect = model.marquee {
            Rectangle()
                .fill(Color.accentColor.opacity(0.12))
                .overlay(Rectangle().stroke(Color.accentColor, style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
                .frame(width: rect.width, height: rect.height)
                .offset(x: rect.minX, y: rect.minY)
        }
    }

    @ViewBuilder
    private func imageBackground(_ node: DiagramNode) -> some View {
        let borderColor = node.borderColorHex.map { Color(hex: $0) }
        let borderWidth = CGFloat(node.resolvedBorderWidth)
        if let data = node.imageData, let nsImage = DiagramImageCache.image(id: node.id, data: data) {
            Image(nsImage: nsImage)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .frame(width: node.width, height: node.height)
                .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                .overlay {
                    if let borderColor, borderWidth > 0 {
                        RoundedRectangle(cornerRadius: 4, style: .continuous).stroke(borderColor, lineWidth: borderWidth)
                    }
                }
        } else {
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .fill(Color.secondary.opacity(0.15))
                .overlay(Image(systemName: "photo").foregroundStyle(.secondary))
        }
    }

    @ViewBuilder
    private func embedBackground(_ node: DiagramNode) -> some View {
        let interacting = model.interactingNodeID == node.id
        let title = node.embedTitle?.isEmpty == false ? node.embedTitle! : "Google document"
        ZStack(alignment: .topLeading) {
            if let url = node.embedURL.flatMap({ GoogleDocRef.parse($0)?.previewURL ?? URL(string: $0) }) {
                EmbedWebView(url: url)
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .allowsHitTesting(interacting) // only the active embed takes events
            } else {
                RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.secondary.opacity(0.12))
            }
            HStack(spacing: 4) {
                Image(systemName: "doc.richtext")
                Text(title).lineLimit(1)
            }
            .font(.system(size: 11, weight: .medium))
            .padding(.horizontal, 6).padding(.vertical, 3)
            .background(.ultraThinMaterial, in: Capsule())
            .padding(4)
            .allowsHitTesting(false)
        }
        .overlay {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .stroke(interacting ? Color.accentColor : Color.black.opacity(0.15), lineWidth: interacting ? 2 : 1)
        }
        .overlay(alignment: .bottomTrailing) {
            if !interacting {
                Text("Double-click to interact")
                    .font(.system(size: 9))
                    .padding(.horizontal, 5).padding(.vertical, 2)
                    .background(.ultraThinMaterial, in: Capsule())
                    .padding(4)
                    .allowsHitTesting(false)
            }
        }
    }

    @ViewBuilder
    private func shapeBackground(_ node: DiagramNode) -> some View {
        let borderColor = node.borderColorHex.map { Color(hex: $0) } ?? Color.black.opacity(0.15)
        let borderWidth = CGFloat(node.resolvedBorderWidth)
        switch node.nodeShape {
        case .rectangle, .frame: // frames render via `frameVisual`; kept for exhaustiveness
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color(hex: node.colorHex))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(borderColor, lineWidth: borderWidth))
        case .ellipse:
            Ellipse()
                .fill(Color(hex: node.colorHex))
                .overlay(Ellipse().stroke(borderColor, lineWidth: borderWidth))
        case .stickyNote:
            RoundedRectangle(cornerRadius: 2, style: .continuous)
                .fill(Color(hex: node.colorHex))
                .shadow(color: Color.black.opacity(0.18), radius: 5, x: 0, y: 3)
                .overlay(
                    RoundedRectangle(cornerRadius: 2, style: .continuous)
                        .stroke(
                            borderWidth > 0 ? borderColor : Color.black.opacity(0.08),
                            lineWidth: borderWidth > 0 ? borderWidth : 0.75
                        )
                )
        case .text:
            // Text tiles are borderless unless a border is explicitly set.
            if let hex = node.borderColorHex, borderWidth > 0 {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .stroke(Color(hex: hex), lineWidth: borderWidth)
            } else {
                Color.clear
            }
        }
    }
}

/// A `WKWebView` tile rendering a Google Doc/Sheet preview. Uses the default
/// (persistent) data store so the user's Google login in the WebView survives
/// across launches (needed for private docs).
private struct EmbedWebView: NSViewRepresentable {
    let url: URL

    func makeNSView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .default()
        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.load(URLRequest(url: url))
        return webView
    }

    func updateNSView(_ webView: WKWebView, context: Context) {}
}

/// A small AppKit text editor for a node label: Return commits (ends editing),
/// Shift+Return inserts a newline. Focuses itself and places the caret at the
/// end when it appears (so type-to-edit continues the just-typed character).
private struct NodeTextEditor: NSViewRepresentable {
    @Binding var text: String
    let fontSize: CGFloat
    let textColor: NSColor
    var onCommit: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NodeTextView {
        let view = NodeTextView()
        view.delegate = context.coordinator
        view.onCommit = onCommit
        view.isRichText = false
        view.drawsBackground = false
        view.backgroundColor = .clear
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isAutomaticDashSubstitutionEnabled = false
        view.isAutomaticTextReplacementEnabled = false
        view.isAutomaticSpellingCorrectionEnabled = false
        // Fixed size (SwiftUI drives the frame = node size); the text is centred
        // vertically via the top inset in `layout()`, not by growing the view.
        view.isVerticallyResizable = false
        view.isHorizontallyResizable = false
        view.textContainer?.widthTracksTextView = true
        view.textContainer?.heightTracksTextView = false
        view.textContainer?.containerSize = NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude)
        view.textContainerInset = NSSize(width: 2, height: 4)
        view.font = .systemFont(ofSize: fontSize)
        view.textColor = textColor
        view.insertionPointColor = textColor
        view.alignment = .center
        view.string = text
        view.setAlignment(.center, range: NSRange(location: 0, length: (text as NSString).length))
        view.setSelectedRange(NSRange(location: (text as NSString).length, length: 0))
        return view
    }

    func updateNSView(_ view: NodeTextView, context: Context) {
        view.onCommit = onCommit
        context.coordinator.parent = self
        if view.font?.pointSize != fontSize {
            view.font = .systemFont(ofSize: fontSize)
            view.needsLayout = true
        }
        view.textColor = textColor
        if view.string != text { view.string = text }
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: NodeTextEditor
        init(_ parent: NodeTextEditor) { self.parent = parent }
        func textDidChange(_ notification: Notification) {
            guard let view = notification.object as? NSTextView else { return }
            parent.text = view.string
        }
    }
}

/// NSTextView where Return commits and Shift+Return inserts a newline; on commit
/// it hands keyboard focus back to the canvas so typing/Tab keep working.
private final class NodeTextView: NSTextView {
    var onCommit: (() -> Void)?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil { window?.makeFirstResponder(self) }
    }

    /// Vertically centre the text (like the non-editing label) by padding the
    /// top inset to `(height - textHeight) / 2`. The change-guard avoids a
    /// layout loop.
    override func layout() {
        if let manager = layoutManager, let container = textContainer {
            manager.ensureLayout(for: container)
            let textHeight = manager.usedRect(for: container).height
            let top = max(0, (bounds.height - textHeight) / 2)
            if abs(textContainerInset.height - top) > 0.5 {
                textContainerInset = NSSize(width: textContainerInset.width, height: top)
            }
        }
        super.layout()
    }

    override func didChangeText() {
        super.didChangeText()
        needsLayout = true
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 36 || event.keyCode == 76 { // Return / keypad Enter
            if event.modifierFlags.contains(.shift) {
                insertNewlineIgnoringFieldEditor(self)
            } else {
                if let document = enclosingScrollView?.documentView { window?.makeFirstResponder(document) }
                onCommit?()
            }
            return
        }
        super.keyDown(with: event)
    }

    override func rightMouseDown(with event: NSEvent) {
        enclosingScrollView?.documentView?.rightMouseDown(with: event)
    }

    override func rightMouseDragged(with event: NSEvent) {
        enclosingScrollView?.documentView?.rightMouseDragged(with: event)
    }

    override func rightMouseUp(with event: NSEvent) {
        enclosingScrollView?.documentView?.rightMouseUp(with: event)
    }
}

/// A scaled-down map of the diagram with a rectangle marking the viewport.
private struct MinimapView: View {
    let world: CGRect
    let nodes: [DiagramNode]
    let viewport: CGRect
    private let maxWidth: CGFloat = 168
    private let maxHeight: CGFloat = 120

    var body: some View {
        let scale = min(maxWidth / max(world.width, 1), maxHeight / max(world.height, 1))
        let size = CGSize(width: world.width * scale, height: world.height * scale)
        Canvas { context, _ in
            func mapped(_ rect: CGRect) -> CGRect {
                CGRect(
                    x: (rect.minX - world.minX) * scale,
                    y: (rect.minY - world.minY) * scale,
                    width: rect.width * scale,
                    height: rect.height * scale
                )
            }
            let orderedNodes = Diagram(nodes: nodes).orderedFrames + nodes.filter { !$0.isFrame }
            for node in orderedNodes {
                let r = mapped(node.frame)
                switch node.nodeShape {
                case .ellipse:
                    let p = Path(ellipseIn: r)
                    context.fill(p, with: .color(Color(hex: node.colorHex)))
                    context.stroke(p, with: .color(.black.opacity(0.2)), lineWidth: 0.5)
                case .rectangle, .frame:
                    let p = Path(roundedRect: r, cornerRadius: 1)
                    context.fill(p, with: .color(Color(hex: node.colorHex)))
                    context.stroke(p, with: .color(.black.opacity(0.2)), lineWidth: 0.5)
                case .stickyNote:
                    let p = Path(r)
                    context.fill(p, with: .color(Color(hex: node.colorHex)))
                    context.stroke(p, with: .color(.black.opacity(0.2)), lineWidth: 0.5)
                case .text:
                    context.fill(Path(r), with: .color(.secondary.opacity(0.4)))
                }
            }
            let vp = mapped(viewport)
            context.fill(Path(vp), with: .color(.accentColor.opacity(0.12)))
            context.stroke(Path(vp), with: .color(.accentColor), lineWidth: 1.5)
        }
        .frame(width: size.width, height: size.height)
        .padding(6)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(.secondary.opacity(0.3)))
        .allowsHitTesting(false)
    }
}

/// A transparent AppKit view that drags its window on mouse-down. Used as the
/// whiteboard toolbar's background so the toolbar can move the (otherwise
/// non-background-movable) window.
private struct WindowDragHandle: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { DragView() }
    func updateNSView(_ nsView: NSView, context: Context) {}

    private final class DragView: NSView {
        override var mouseDownCanMoveWindow: Bool { true }
        override func mouseDown(with event: NSEvent) {
            window?.performDrag(with: event)
        }
    }
}

/// Figure-friendly colours (includes white/black, unlike the note palette).
private enum NodeColorPalette {
    static let presets = [
        "#FFFFFF", "#F3F4F6", "#111827",
        "#FDE68A", "#FCD34D", "#FDBA74",
        "#FCA5A5", "#F9A8D4", "#C4B5FD",
        "#93C5FD", "#86EFAC", "#A7F3D0",
    ]
}

/// Shows the shape-to-add previewed in each palette colour; picking one inserts
/// a node of that colour.
private struct ShapePalettePopover: View {
    let shape: NodeShape
    var onPick: (String) -> Void
    private let columns = Array(repeating: GridItem(.fixed(46), spacing: 10), count: 3)

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Insert \(shape.title)")
                .font(.caption).foregroundStyle(.secondary)
            LazyVGrid(columns: columns, spacing: 10) {
                ForEach(NodeColorPalette.presets, id: \.self) { hex in
                    Button { onPick(hex) } label: { preview(hex) }
                        .buttonStyle(.plain)
                }
            }
        }
        .padding(12)
        .frame(width: 200)
    }

    @ViewBuilder
    private func preview(_ hex: String) -> some View {
        let border = Color.black.opacity(0.18)
        Group {
            switch shape {
            case .rectangle, .frame:
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Color(hex: hex))
                    .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).stroke(border))
            case .ellipse:
                Ellipse().fill(Color(hex: hex)).overlay(Ellipse().stroke(border))
            case .stickyNote:
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(Color(hex: hex))
                    .overlay(RoundedRectangle(cornerRadius: 2, style: .continuous).stroke(Color.black.opacity(0.12), lineWidth: 0.75))
                    .shadow(color: .black.opacity(0.16), radius: 2, x: 0, y: 1.5)
                    .frame(width: 32, height: 32)
            case .text:
                Text("Aa").font(.headline).foregroundStyle(Color(hex: hex))
            }
        }
        .frame(width: 46, height: 32)
    }
}

/// Palette + custom colour picker for a diagram node.
private struct NodeColorPopover: View {
    @Binding var hex: String
    private let columns = Array(repeating: GridItem(.fixed(26), spacing: 8), count: 4)

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            LazyVGrid(columns: columns, spacing: 8) {
                ForEach(NodeColorPalette.presets, id: \.self) { preset in
                    Circle()
                        .fill(Color(hex: preset))
                        .frame(width: 26, height: 26)
                        .overlay(Circle().stroke(Color.primary.opacity(hex == preset ? 0.9 : 0.15),
                                                 lineWidth: hex == preset ? 2 : 1))
                        .onTapGesture { hex = preset }
                }
            }
            Divider()
            ColorPicker("Custom color", selection: Binding(
                get: { Color(hex: hex) },
                set: { hex = $0.toHex() }
            ))
            .font(.system(size: 12))
        }
        .padding(12)
        .frame(width: 180)
    }
}
