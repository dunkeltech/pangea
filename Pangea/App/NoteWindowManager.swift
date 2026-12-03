// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Jan Gehring
//
// This file is part of Pangea. See the LICENSE file for details.

import AppKit
import SwiftData
import SwiftUI

/// Owns the lifecycle of every note window: creating, restoring, positioning,
/// persisting frames, group visibility and deleting.
@MainActor
final class NoteWindowManager: NSObject, NSWindowDelegate {
    private let modelContainer: ModelContainer
    private let modelContext: ModelContext
    private let appearanceSettings: AppearanceSettings
    private let aiSettings: AISettings
    private let behaviorSettings: BehaviorSettings
    private let miroExport: MiroExportService
    private let googleDocs: GoogleDocService
    private var windows: [UUID: NoteWindow] = [:]
    private var notes: [UUID: Note] = [:]
    private var controllers: [UUID: RichTextController] = [:]
    private var overviewSuppression = OverviewWindowSuppression()
    private var fadeGenerations: [ObjectIdentifier: Int] = [:]
    private var fadingOutWindows: Set<ObjectIdentifier> = []

    /// Hook invoked when a note's text changes (wired to the embedding service).
    var onNoteContentChanged: ((Note) -> Void)?
    /// Hook invoked to open the KI research assistant for a note.
    var onOpenAssistant: ((Note, RichTextController) -> Void)?
    /// Hook invoked to open the KI research assistant for a whiteboard, passing a
    /// diagram-text context provider and an insert-as-node handler.
    var onOpenWhiteboardAssistant: ((Note, @escaping () -> String, @escaping (String) -> Void) -> Void)?

    init(modelContainer: ModelContainer, appearanceSettings: AppearanceSettings, aiSettings: AISettings, behaviorSettings: BehaviorSettings, miroExport: MiroExportService, googleDocs: GoogleDocService) {
        self.modelContainer = modelContainer
        self.modelContext = modelContainer.mainContext
        self.appearanceSettings = appearanceSettings
        self.aiSettings = aiSettings
        self.behaviorSettings = behaviorSettings
        self.miroExport = miroExport
        self.googleDocs = googleDocs
        super.init()
    }

    // MARK: - Restore

    /// Opens a window for every persisted note. Call once at launch.
    func restoreAllNotes(revealWindows: Bool = true) {
        let descriptor = FetchDescriptor<Note>(sortBy: [SortDescriptor(\.createdAt)])
        let stored = (try? modelContext.fetch(descriptor)) ?? []
        for note in stored {
            openWindow(for: note, revealWindow: revealWindows)
        }
    }

    // MARK: - Create

    /// Creates a new note near the screen centre (cascaded) and shows it.
    @discardableResult
    func createNote(revealWindow: Bool = true) -> Note {
        createNote(content: "", revealWindow: revealWindow)
    }

    /// Creates a new note with the given content (e.g. from an AI answer) and shows it.
    @discardableResult
    func createNote(content: String, revealWindow: Bool = true) -> Note {
        let frame = cascadedFrame()
        let note = Note(
            content: content,
            positionX: frame.origin.x,
            positionY: frame.origin.y,
            width: frame.width,
            height: frame.height
        )
        modelContext.insert(note)
        try? modelContext.save()
        openWindow(for: note, revealWindow: revealWindow)
        if revealWindow && !overviewSuppression.isActive {
            windows[note.id]?.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        }
        return note
    }

    /// Opens the KI research assistant for a note, routing "insert" back into the
    /// given controller (e.g. the overview board's inline editor).
    func openAssistant(for note: Note, controller: RichTextController) {
        onOpenAssistant?(note, controller)
    }

    /// Creates a new whiteboard (diagram) note and shows it.
    @discardableResult
    func createWhiteboard(revealWindow: Bool = true) -> Note {
        let frame = cascadedFrame(size: Note.defaultWhiteboardSize)
        let note = Note(
            positionX: frame.origin.x,
            positionY: frame.origin.y,
            width: frame.width,
            height: frame.height,
            kind: .whiteboard
        )
        modelContext.insert(note)
        try? modelContext.save()
        openWindow(for: note, revealWindow: revealWindow)
        if revealWindow && !overviewSuppression.isActive {
            windows[note.id]?.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        }
        return note
    }

    // MARK: - Window creation

    private func openWindow(for note: Note, revealWindow: Bool = true) {
        guard windows[note.id] == nil else {
            if revealWindow && !overviewSuppression.isActive {
                windows[note.id]?.makeKeyAndOrderFront(nil)
            }
            return
        }

        let frame = NSRect(x: note.positionX, y: note.positionY, width: note.width, height: note.height)
        let window = NoteWindow(noteID: note.id, contentRect: frame)
        window.delegate = self
        // Whiteboards need every in-canvas drag (moving nodes, resizing, panning);
        // background window-dragging would swallow those, so it's disabled and the
        // board's toolbar acts as the drag handle instead.
        window.isMovableByWindowBackground = note.noteKind != .whiteboard

        let controller = controllers[note.id] ?? RichTextController()
        controllers[note.id] = controller

        let rootView = NoteView(
            note: note,
            onClose: { [weak self] in self?.deleteNote(id: note.id) },
            onGroupChanged: { [weak self] in self?.refreshVisibility(for: note.id) },
            onContentChanged: { [weak self] in self?.onNoteContentChanged?(note) },
            onPinToggled: { [weak self] in self?.applyPinLevel(for: note.id) },
            onHide: { [weak self] in self?.hideNote(id: note.id) },
            onHideOthers: { [weak self] in self?.hideOthers(except: note.id) },
            onOpenAssistant: { [weak self] in self?.onOpenAssistant?(note, controller) },
            onOpenWhiteboardAssistant: { [weak self] context, insertNode in
                self?.onOpenWhiteboardAssistant?(note, context, insertNode)
            },
            onRevealWhiteboard: { [weak self] targetID in
                self?.reveal(noteID: targetID)
            },
            richController: controller
        )
        .modelContainer(modelContainer)
        .environment(appearanceSettings)
        .environment(aiSettings)
        .environment(miroExport)
        .environment(googleDocs)

        window.contentView = NSHostingView(rootView: rootView)

        windows[note.id] = window
        notes[note.id] = note
        window.level = note.isPinned ? .floating : .normal
        if isNoteVisible(note) {
            if overviewSuppression.isActive {
                if revealWindow {
                    overviewSuppression.forceEligible(note.id)
                } else {
                    overviewSuppression.setEligible(true, for: note.id)
                }
            } else if revealWindow {
                window.orderFront(nil)
            }
        }
    }

    /// Pinned notes float above normal windows; unpinned behave normally (spec §2.1).
    func applyPinLevel(for id: UUID) {
        guard let window = windows[id], let note = notes[id] else { return }
        window.level = note.isPinned ? .floating : .normal
    }

    // MARK: - Delete

    func deleteNote(id: UUID) {
        overviewSuppression.clear(id)
        if let window = windows[id] {
            let key = ObjectIdentifier(window)
            fadingOutWindows.remove(key)
            fadeGenerations.removeValue(forKey: key)
            window.delegate = nil
            window.close()
            windows[id] = nil
        }
        if let note = notes[id] {
            if note.noteKind == .whiteboard {
                WhiteboardReferenceSync.detachReferences(
                    toSourceWhiteboard: id,
                    frameIDs: nil,
                    in: modelContext,
                    senderID: UUID()
                )
            }
            modelContext.delete(note)
            try? modelContext.save()
        }
        notes[id] = nil
        controllers[id] = nil
    }

    // MARK: - Groups

    /// All groups, ordered for menu display.
    func allGroups() -> [NoteGroup] {
        let descriptor = FetchDescriptor<NoteGroup>(
            sortBy: [SortDescriptor(\.sortOrder), SortDescriptor(\.name)]
        )
        return (try? modelContext.fetch(descriptor)) ?? []
    }

    /// Deletes a group. Its notes are kept but ungrouped (and re-shown if the
    /// group had been hidden).
    func deleteGroup(_ group: NoteGroup) {
        let groupID = group.id
        let descriptor = FetchDescriptor<Note>(predicate: #Predicate { $0.groupID == groupID })
        let members = (try? modelContext.fetch(descriptor)) ?? []
        for note in members {
            note.groupID = nil
        }
        modelContext.delete(group)
        try? modelContext.save()
        for note in members {
            refreshVisibility(for: note.id)
        }
    }

    /// Toggles a group's visibility and shows/hides all of its note windows.
    func setVisibility(_ visible: Bool, forGroup group: NoteGroup) {
        group.isVisible = visible
        try? modelContext.save()
        for (id, window) in windows {
            guard let note = notes[id], note.groupID == group.id else { continue }
            let shouldShow = visible && !note.isHidden
            if overviewSuppression.isActive {
                overviewSuppression.setEligible(shouldShow, for: id)
                if !shouldShow { fadeOut(window) }
            } else {
                shouldShow ? fadeIn(window) : fadeOut(window)
            }
        }
    }

    /// Brings a note's window to the front, revealing it if it was hidden.
    func reveal(noteID id: UUID) {
        guard let window = windows[id] else { return }
        if let note = notes[id], note.isHidden {
            note.isHidden = false
            try? modelContext.save()
        }
        overviewSuppression.clear(id)
        fadeIn(window)
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    /// Hides ("closes") a note's window without deleting the note.
    func hideNote(id: UUID) {
        guard let window = windows[id], let note = notes[id] else { return }
        note.isHidden = true
        note.updatedAt = Date()
        try? modelContext.save()
        overviewSuppression.clear(id)
        fadeOut(window)
    }

    /// Re-shows a previously hidden note.
    func showNote(id: UUID) {
        guard let note = notes[id] else { return }
        note.isHidden = false
        try? modelContext.save()
        if overviewSuppression.isActive {
            refreshVisibility(for: id)
        } else {
            reveal(noteID: id)
        }
    }

    /// Currently hidden notes, for the "reopen" menu.
    func hiddenNotes() -> [Note] {
        notes.values
            .filter { $0.isHidden }
            .sorted { $0.updatedAt > $1.updatedAt }
    }

    /// Temporarily hides every note window (does not change per-note state).
    func hideAll() {
        overviewSuppression.clearAll()
        for window in windows.values { fadeOut(window) }
    }

    /// Temporarily hides every note/whiteboard window except `activeID`
    /// (does not change per-note `isHidden` or group visibility).
    func hideOthers(except activeID: UUID) {
        for id in NoteVisibility.windowIDsToHide(from: windows.keys, keeping: activeID) {
            overviewSuppression.clear(id)
            if let window = windows[id] { fadeOut(window) }
        }
        if let activeWindow = windows[activeID] {
            fadeIn(activeWindow)
            activeWindow.makeKeyAndOrderFront(nil)
        }
    }

    /// Re-shows every note that should be visible (respects per-note hide +
    /// group visibility). Notes are pulled onto the *current* Space.
    func showAll() {
        let groups = allGroups()
        if overviewSuppression.isActive {
            for (id, note) in notes where NoteVisibility.isVisible(note: note, groups: groups) {
                overviewSuppression.forceEligible(id)
            }
            return
        }
        NSApp.activate(ignoringOtherApps: true)
        for (id, window) in windows {
            guard let note = notes[id], NoteVisibility.isVisible(note: note, groups: groups) else { continue }
            fadeInOnActiveSpace(window)
        }
    }

    /// Hides all individual note/whiteboard windows while the Overview is open,
    /// and restores previously visible windows once the Overview closes.
    func setOverviewVisible(_ visible: Bool) {
        if visible {
            let visibleIDs = windows.compactMap { id, window in
                (window.isVisible && !fadingOutWindows.contains(ObjectIdentifier(window))) ? id : nil
            }
            let enrollEligibleNotes = !behaviorSettings.startInOverview
            guard overviewSuppression.begin(visibleNoteIDs: visibleIDs, enrollEligibleNotes: enrollEligibleNotes) else { return }
            for id in visibleIDs {
                if let window = windows[id] { fadeOut(window) }
            }
        } else {
            let idsToRestore = overviewSuppression.end()
            guard !idsToRestore.isEmpty else { return }
            let groups = allGroups()
            for id in idsToRestore {
                guard let window = windows[id],
                      let note = notes[id],
                      NoteVisibility.isVisible(note: note, groups: groups) else { continue }
                fadeIn(window)
            }
        }
    }

    /// Whether at least one note/whiteboard window is currently visible on screen.
    var hasVisibleWindows: Bool {
        windows.values.contains { $0.isVisible && !fadingOutWindows.contains(ObjectIdentifier($0)) }
    }

    /// Brings note windows to the front (e.g. on Dock icon click).
    /// When `visibleOnly` is true, only already-open windows are brought forward.
    func bringAllToFront(visibleOnly: Bool = false) {
        guard !overviewSuppression.isActive else { return }
        NSApp.activate(ignoringOtherApps: true)
        let groups = allGroups()
        var keyWindow: NSWindow?
        for (id, window) in windows {
            if visibleOnly {
                guard window.isVisible && !fadingOutWindows.contains(ObjectIdentifier(window)) else { continue }
            } else {
                guard let note = notes[id], NoteVisibility.isVisible(note: note, groups: groups) else { continue }
            }
            window.orderFront(nil)
            if keyWindow == nil { keyWindow = window }
        }
        keyWindow?.makeKey()
    }

    /// Re-evaluates a single note's window visibility (after a group change).
    func refreshVisibility(for id: UUID) {
        guard let window = windows[id], let note = notes[id] else { return }
        let visible = isNoteVisible(note)
        if overviewSuppression.isActive {
            overviewSuppression.setEligible(visible, for: id)
            if !visible { fadeOut(window) }
        } else {
            visible ? fadeIn(window) : fadeOut(window)
        }
    }

    private func isNoteVisible(_ note: Note) -> Bool {
        NoteVisibility.isVisible(note: note, groups: allGroups())
    }

    // MARK: - Fade animations

    private func nextFadeGeneration(for window: NSWindow) -> Int {
        let key = ObjectIdentifier(window)
        let next = (fadeGenerations[key] ?? 0) + 1
        fadeGenerations[key] = next
        return next
    }

    private func fadeIn(_ window: NSWindow) {
        let key = ObjectIdentifier(window)
        let isFadingOut = fadingOutWindows.remove(key) != nil
        guard !window.isVisible || window.alphaValue < 1 || isFadingOut else { return }
        _ = nextFadeGeneration(for: window)
        window.alphaValue = 0
        window.orderFront(nil)
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.2
            window.animator().alphaValue = 1
        }
    }

    /// Shows a window on the currently active Space (not the Space where it was
    /// last visible). Briefly joins all Spaces to get pulled to the current one,
    /// then pins back to normal so it stays put.
    private func fadeInOnActiveSpace(_ window: NSWindow) {
        let key = ObjectIdentifier(window)
        fadingOutWindows.remove(key)
        _ = nextFadeGeneration(for: window)
        let original = window.collectionBehavior
        window.collectionBehavior.insert(.canJoinAllSpaces)
        window.alphaValue = 0
        window.orderFront(nil)
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.2
            window.animator().alphaValue = 1
        }
        // Restore on the next tick, once the window is on the current Space.
        DispatchQueue.main.async {
            MainActor.assumeIsolated { window.collectionBehavior = original }
        }
    }

    private func fadeOut(_ window: NSWindow) {
        guard window.isVisible else { return }
        let key = ObjectIdentifier(window)
        let generation = nextFadeGeneration(for: window)
        fadingOutWindows.insert(key)
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.2
            window.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            // Completion fires on the main thread; hop back onto the actor.
            MainActor.assumeIsolated {
                guard let self, self.fadeGenerations[key] == generation else { return }
                self.fadingOutWindows.remove(key)
                window.orderOut(nil)
                window.alphaValue = 1
            }
        })
    }

    // MARK: - Frame persistence (NSWindowDelegate)

    func windowDidMove(_ notification: Notification) {
        persistFrame(from: notification)
    }

    func windowDidResize(_ notification: Notification) {
        persistFrame(from: notification)
    }

    private func persistFrame(from notification: Notification) {
        guard let window = notification.object as? NoteWindow,
              let note = notes[window.noteID] else { return }
        let frame = window.frame
        note.positionX = frame.origin.x
        note.positionY = frame.origin.y
        note.width = frame.width
        note.height = frame.height
        note.updatedAt = Date()
        try? modelContext.save()
    }

    // MARK: - Layout helpers

    private func cascadedFrame(size: CGSize = Note.defaultSize) -> NSRect {
        let visible = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame
            ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let step = CGFloat(windows.count % 8) * 28
        let x = visible.midX - size.width / 2 + step
        let y = visible.midY - size.height / 2 - step
        return NSRect(x: x, y: y, width: size.width, height: size.height)
    }
}
