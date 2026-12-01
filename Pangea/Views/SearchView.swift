// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Jan Gehring
//
// This file is part of Pangea. See the LICENSE file for details.

import SwiftUI
import SwiftData

/// Spotlight-style incremental full-text search over all notes.
struct SearchView: View {
    /// Brings the chosen note to the front.
    var onSelect: (UUID) -> Void
    /// Dismisses the search panel.
    var onClose: () -> Void

    @Query(sort: [SortDescriptor(\Note.updatedAt, order: .reverse)])
    private var allNotes: [Note]

    @State private var query = ""
    @State private var selectedTags: Set<String> = []
    @State private var selectionID: UUID?
    @FocusState private var searchFocused: Bool

    private var results: [Note] { NoteSearch.filter(allNotes, query: query, tags: selectedTags) }
    private var availableTags: [String] { TagParser.allTags(in: allNotes) }
    private var hasFilter: Bool { !query.isEmpty || !selectedTags.isEmpty }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField("Search notes…", text: $query)
                    .textFieldStyle(.plain)
                    .font(.system(size: 18))
                    .focused($searchFocused)
                    .onSubmit(selectCurrent)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 14)

            if !availableTags.isEmpty {
                Divider()
                tagBar
            }

            if hasFilter {
                Divider()
                if results.isEmpty {
                    Text("No matches")
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 18)
                        .padding(.vertical, 12)
                } else {
                    resultsList
                }
            }
        }
        .frame(width: 540)
        .background(.ultraThinMaterial)
        .onAppear {
            selectionID = results.first?.id
            // Let the panel finish becoming key before grabbing first responder.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                searchFocused = true
            }
        }
        .onChange(of: query) { _, _ in
            selectionID = results.first?.id
        }
        .onChange(of: selectedTags) { _, _ in
            selectionID = results.first?.id
        }
        .onExitCommand(perform: onClose)
    }

    private var tagBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(availableTags, id: \.self) { tag in
                    let selected = selectedTags.contains(tag)
                    Button {
                        if selected { selectedTags.remove(tag) } else { selectedTags.insert(tag) }
                    } label: {
                        Text("#\(tag)")
                            .font(.system(size: 12))
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .background(selected ? Color.accentColor.opacity(0.25) : Color.secondary.opacity(0.12),
                                        in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 8)
        }
    }

    private var resultsList: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(results) { note in
                    row(for: note)
                        .background(note.id == selectionID ? Color.accentColor.opacity(0.18) : .clear)
                        .contentShape(Rectangle())
                        .onTapGesture { onSelect(note.id); onClose() }
                        .onHover { if $0 { selectionID = note.id } }
                }
            }
        }
        .frame(maxHeight: 360)
    }

    private func row(for note: Note) -> some View {
        HStack(spacing: 12) {
            Circle()
                .fill(Color(hex: note.colorHex))
                .frame(width: 12, height: 12)
                .overlay(Circle().stroke(.primary.opacity(0.15), lineWidth: 1))
            if note.noteKind == .whiteboard {
                Image(systemName: "scribble.variable")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
            Text(NoteSearch.displayTitle(for: note))
                .lineLimit(1)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
    }

    private func selectCurrent() {
        if let id = selectionID ?? results.first?.id {
            onSelect(id)
            onClose()
        }
    }
}
