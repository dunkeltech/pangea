// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Jan Gehring
//
// This file is part of Pangea. See the LICENSE file for details.

import SwiftUI
import SwiftData

/// Actions the overview board delegates back to the app / window manager so the
/// desktop sticky windows stay in sync.
struct OverviewActions {
    var newNote: () -> Note
    var newWhiteboard: () -> Note
    var reveal: (UUID) -> Void
    var hide: (UUID) -> Void
    var show: (UUID) -> Void
    var delete: (UUID) -> Void
    var contentChanged: (Note) -> Void
    var pinToggled: (UUID) -> Void
    var groupChanged: (UUID) -> Void
    var openAssistant: (Note, RichTextController) -> Void
}

/// A single "home base" window listing every note as a card, filterable by
/// group / tag / visibility, with the selected note editable inline (reusing
/// the full `NoteView`).
struct OverviewView: View {
    let actions: OverviewActions

    @Environment(\.modelContext) private var modelContext
    @Query(sort: [SortDescriptor(\Note.updatedAt, order: .reverse)])
    private var allNotes: [Note]
    @Query(sort: [SortDescriptor(\NoteGroup.sortOrder), SortDescriptor(\NoteGroup.name)])
    private var groups: [NoteGroup]

    @AppStorage("overview.sidebarVisible") private var sidebarVisible = true
    @AppStorage("overview.contentListVisible") private var contentListVisible = true
    @State private var scope: OverviewScope = .all
    @State private var query = ""
    @State private var selectedTags: Set<String> = []
    @State private var selectionID: UUID?
    @State private var renamingNote: Note?
    @State private var renameDraft = ""
    @StateObject private var detailController = RichTextController()

    private var layoutState: OverviewLayoutState {
        OverviewLayoutState(sidebarVisible: sidebarVisible, contentListVisible: contentListVisible)
    }

    private var columnVisibilityBinding: Binding<NavigationSplitViewVisibility> {
        Binding(
            get: { layoutState.visibility },
            set: { newValue in
                var state = layoutState
                state.apply(newValue)
                sidebarVisible = state.sidebarVisible
                contentListVisible = state.contentListVisible
            }
        )
    }

    private func updateLayout(_ mutate: (inout OverviewLayoutState) -> Void) {
        var state = layoutState
        mutate(&state)
        withAnimation(.easeInOut(duration: 0.2)) {
            sidebarVisible = state.sidebarVisible
            contentListVisible = state.contentListVisible
        }
    }

    private var results: [Note] {
        OverviewFilter.notes(allNotes, scope: scope, query: query, tags: selectedTags)
    }

    private var availableTags: [String] { TagParser.allTags(in: allNotes) }

    private var selectedNote: Note? {
        guard let id = selectionID else { return nil }
        return allNotes.first { $0.id == id }
    }

    var body: some View {
        NavigationSplitView(columnVisibility: columnVisibilityBinding) {
            sidebar
                .navigationSplitViewColumnWidth(min: 180, ideal: 210, max: 280)
        } content: {
            gridColumn
                .navigationSplitViewColumnWidth(min: 300, ideal: 380)
        } detail: {
            detailColumn
        }
        .navigationTitle("Overview")
        .toolbar(removing: .sidebarToggle)
        .toolbar {
            ToolbarItemGroup(placement: .navigation) {
                Button {
                    updateLayout { $0.toggleSidebar() }
                } label: {
                    Label("Toggle sidebar", systemImage: "sidebar.left")
                }
                .help("Toggle sidebar")
                .keyboardShortcut("s", modifiers: [.control, .command])

                Button {
                    updateLayout { $0.toggleContentList() }
                } label: {
                    Label("Toggle note list", systemImage: "sidebar.squares.left")
                }
                .help("Toggle note list")
                .keyboardShortcut("\\", modifiers: .command)
            }
        }
        .alert("Rename whiteboard", isPresented: Binding(
            get: { renamingNote != nil },
            set: { if !$0 { renamingNote = nil } }
        )) {
            TextField("Name", text: $renameDraft)
            Button("Save") { commitRename() }
            Button("Cancel", role: .cancel) { renamingNote = nil }
        }
    }

    // MARK: - Sidebar

    private var sidebar: some View {
        VStack(spacing: 0) {
            List(selection: $scope) {
                Section("Notes") {
                    Label("All", systemImage: "square.grid.2x2").tag(OverviewScope.all)
                    Label("Ungrouped", systemImage: "tray").tag(OverviewScope.ungrouped)
                    Label("Hidden", systemImage: "eye.slash").tag(OverviewScope.hidden)
                }
                if !groups.isEmpty {
                    Section("Groups") {
                        ForEach(groups) { group in
                            Label(group.name, systemImage: "folder").tag(OverviewScope.group(group.id))
                        }
                    }
                }
            }
            .listStyle(.sidebar)

            if !availableTags.isEmpty {
                Divider()
                tagFilter
            }
        }
    }

    private var tagFilter: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Tags").font(.caption).foregroundStyle(.secondary)
                Spacer()
                if !selectedTags.isEmpty {
                    Button("Reset") { selectedTags.removeAll() }
                        .buttonStyle(.plain)
                        .font(.caption)
                        .foregroundStyle(.tint)
                }
            }
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 60), spacing: 6)], alignment: .leading, spacing: 6) {
                    ForEach(availableTags, id: \.self) { tag in
                        let on = selectedTags.contains(tag)
                        Button {
                            if on { selectedTags.remove(tag) } else { selectedTags.insert(tag) }
                        } label: {
                            Text("#\(tag)")
                                .font(.caption)
                                .lineLimit(1)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(on ? Color.accentColor.opacity(0.25) : Color.secondary.opacity(0.12),
                                            in: Capsule())
                                .overlay(Capsule().stroke(on ? Color.accentColor : .clear, lineWidth: 1))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .frame(maxHeight: 150)
        }
        .padding(10)
    }

    // MARK: - Grid column

    private var gridColumn: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Search…", text: $query)
                    .textFieldStyle(.plain)
                if !query.isEmpty {
                    Button { query = "" } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.plain)
                        .foregroundStyle(.secondary)
                }
                Menu {
                    Button {
                        let note = actions.newNote()
                        scope = .all
                        selectionID = note.id
                    } label: { Label("New note", systemImage: "note.text") }
                    Button {
                        let note = actions.newWhiteboard()
                        scope = .all
                        selectionID = note.id
                    } label: { Label("New whiteboard", systemImage: "scribble.variable") }
                } label: {
                    Label("New", systemImage: "plus")
                }
                .menuIndicator(.hidden)
                .fixedSize()
            }
            .padding(10)
            Divider()

            if results.isEmpty {
                Spacer()
                Text(allNotes.isEmpty ? "No notes yet" : "No matches")
                    .foregroundStyle(.secondary)
                Spacer()
            } else {
                ScrollView {
                    LazyVGrid(
                        columns: [GridItem(.adaptive(minimum: 160, maximum: 240), spacing: 12)],
                        spacing: 12
                    ) {
                        ForEach(results) { note in
                            card(for: note)
                        }
                    }
                    .padding(12)
                }
            }
        }
    }

    private func card(for note: Note) -> some View {
        let selected = note.id == selectionID
        let textColor = NoteColor.textColor(forHex: note.colorHex)
        let tags = TagParser.tags(in: note.content)
        let stats = TodoParser.stats(in: note.content)

        let isWhiteboard = note.noteKind == .whiteboard
        let hasWhiteboardTitle = isWhiteboard && note.whiteboardTitle != nil
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 4) {
                if isWhiteboard {
                    Image(systemName: "scribble.variable")
                        .font(.system(size: 11))
                        .foregroundStyle(textColor.opacity(0.8))
                }
                Text(NoteSearch.displayTitle(for: note))
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(textColor)
                    .lineLimit(2)
                Spacer(minLength: 0)
                if note.isPinned {
                    Image(systemName: "pin.fill").font(.system(size: 9)).foregroundStyle(textColor.opacity(0.7))
                }
            }

            if hasWhiteboardTitle {
                Text("Whiteboard")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(textColor.opacity(0.65))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(textColor.opacity(0.08), in: Capsule())
            }

            if let stats {
                let complete = stats.done == stats.total
                Label("\(stats.done)/\(stats.total)", systemImage: complete ? "checklist.checked" : "checklist")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(complete ? .green : textColor.opacity(0.75))
            }

            if !tags.isEmpty {
                Text(tags.map { "#\($0)" }.joined(separator: " "))
                    .font(.system(size: 10))
                    .foregroundStyle(textColor.opacity(0.7))
                    .lineLimit(1)
            }

            Spacer(minLength: 0)

            HStack {
                if let group = groups.first(where: { $0.id == note.groupID }) {
                    Label(group.name, systemImage: "folder")
                        .font(.system(size: 9))
                        .foregroundStyle(textColor.opacity(0.65))
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                if note.isHidden {
                    Image(systemName: "eye.slash").font(.system(size: 9)).foregroundStyle(textColor.opacity(0.6))
                }
            }
        }
        .padding(10)
        .frame(height: 110, alignment: .topLeading)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(hex: note.colorHex), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(selected ? Color.accentColor : Color.black.opacity(0.08),
                        lineWidth: selected ? 2.5 : 1)
        )
        .opacity(note.isHidden ? 0.6 : 1)
        .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .onTapGesture { selectionID = note.id }
        .contextMenu { cardMenu(for: note) }
    }

    @ViewBuilder
    private func cardMenu(for note: Note) -> some View {
        Button { actions.reveal(note.id) } label: { Label("Show on desktop", systemImage: "macwindow") }
        if note.noteKind == .whiteboard {
            Button {
                renameDraft = note.title
                renamingNote = note
            } label: { Label("Rename…", systemImage: "pencil") }
        }
        if note.isHidden {
            Button { actions.show(note.id) } label: { Label("Show", systemImage: "eye") }
        } else {
            Button { actions.hide(note.id) } label: { Label("Hide", systemImage: "eye.slash") }
        }
        Divider()
        Button(role: .destructive) {
            if selectionID == note.id { selectionID = nil }
            actions.delete(note.id)
        } label: { Label("Delete", systemImage: "trash") }
    }

    private func commitRename() {
        guard let note = renamingNote else { return }
        renamingNote = nil
        let trimmed = renameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard note.title != trimmed else { return }
        note.title = trimmed
        let resolved = WhiteboardReferenceSync.resolveDiagram(for: note, in: modelContext)
        WhiteboardReferenceSync.syncContentSummary(for: note, resolvedDiagram: resolved.diagram)
        note.updatedAt = Date()
        try? modelContext.save()
        WhiteboardReferenceSync.postDidChange(whiteboardID: note.id, senderID: UUID())
        actions.contentChanged(note)
    }

    // MARK: - Detail column

    @ViewBuilder
    private var detailColumn: some View {
        if let note = selectedNote {
            NoteView(
                note: note,
                onClose: {
                    let id = note.id
                    selectionID = nil
                    actions.delete(id)
                },
                onGroupChanged: { actions.groupChanged(note.id) },
                onContentChanged: { actions.contentChanged(note) },
                onPinToggled: { actions.pinToggled(note.id) },
                onHide: { actions.hide(note.id) },
                onOpenAssistant: { actions.openAssistant(note, detailController) },
                onRevealWhiteboard: { targetID in selectionID = targetID },
                richController: detailController
            )
            .id(note.id)
            .padding(12)
            .frame(minWidth: 320, minHeight: 300)
        } else {
            VStack(spacing: 10) {
                Image(systemName: "note.text")
                    .font(.system(size: 34))
                    .foregroundStyle(.secondary)
                Text("Select a note")
                    .foregroundStyle(.secondary)
                if !contentListVisible {
                    Button("Show note list") {
                        updateLayout { $0.toggleContentList() }
                    }
                    .buttonStyle(.bordered)
                }
            }
            .frame(minWidth: 320, maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}
