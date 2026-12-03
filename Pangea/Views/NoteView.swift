// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Jan Gehring
//
// This file is part of Pangea. See the LICENSE file for details.

import SwiftUI
import SwiftData

/// The paper-styled content of a single note: coloured background, rounded
/// corners, a rich-text editor and a hover action bar.
struct NoteView: View {
    @Bindable var note: Note
    var onClose: () -> Void
    var onGroupChanged: () -> Void
    var onContentChanged: () -> Void
    var onPinToggled: () -> Void
    /// Hides ("closes") the note without deleting it.
    var onHide: () -> Void
    /// Hides all other notes/whiteboards in the free view except this one (`nil` in overview).
    var onHideOthers: (() -> Void)? = nil
    /// Opens the note-scoped KI research assistant.
    var onOpenAssistant: () -> Void
    /// Opens the KI research assistant for a whiteboard, with a diagram-text
    /// context provider and a handler to insert an answer as a node.
    var onOpenWhiteboardAssistant: ((_ context: @escaping () -> String, _ onInsertNode: @escaping (String) -> Void) -> Void)? = nil
    /// Reveals/selects another whiteboard (e.g. "Jump to source" on a linked frame).
    var onRevealWhiteboard: ((UUID) -> Void)? = nil
    /// Owned by the window manager so the assistant can insert text back.
    let richController: RichTextController

    @Environment(\.modelContext) private var modelContext
    @Environment(AppearanceSettings.self) private var appearance
    @Environment(AISettings.self) private var aiSettings
    @Query(sort: [SortDescriptor(\NoteGroup.sortOrder), SortDescriptor(\NoteGroup.name)])
    private var groups: [NoteGroup]
    @State private var isHovering = false
    @State private var showMarkdownPreview = false
    @State private var showColorPopover = false
    @State private var showGroupPopover = false
    @State private var showNewGroupAlert = false
    @State private var newGroupName = ""

    /// Space reserved at the bottom of the editor/preview so the floating action
    /// bar never overlaps text or the scrollbar.
    private let actionBarInset: CGFloat = 40

    private var textColor: Color { NoteColor.textColor(forHex: note.colorHex) }
    private var isDarkText: Bool { NoteColor.luminance(ofHex: note.colorHex) > 0.45 }
    private var todoStats: TodoParser.Stats? { TodoParser.stats(in: note.content) }
    private var isWhiteboard: Bool { note.noteKind == .whiteboard }

    private var barIsVisible: Bool {
        isHovering || showColorPopover || showGroupPopover || showNewGroupAlert
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color(hex: note.colorHex))

            if isWhiteboard {
                WhiteboardView(
                    note: note,
                    onContentChanged: onContentChanged,
                    onOpenAssistant: onOpenWhiteboardAssistant,
                    onRevealWhiteboard: onRevealWhiteboard
                )
            } else if showMarkdownPreview {
                GeometryReader { geo in
                    ScrollView([.vertical, .horizontal]) {
                        MarkdownView(
                            markdown: note.content,
                            maxTextWidth: max(0, geo.size.width - 28),
                            scrollableTables: false
                        )
                        .foregroundStyle(textColor)
                        .padding(.horizontal, 14)
                        .padding(.top, 12)
                        .padding(.bottom, actionBarInset)
                        // Pin to the top-left; without a min size a two-axis
                        // ScrollView centres content that is smaller than it.
                        .frame(minWidth: geo.size.width, minHeight: geo.size.height, alignment: .topLeading)
                    }
                }
            } else {
                RichTextEditor(
                    note: note,
                    controller: richController,
                    fontName: appearance.fontName,
                    fontSize: CGFloat(appearance.fontSize),
                    isDarkText: isDarkText,
                    autoList: appearance.autoListFormatting,
                    onChange: onContentChanged
                )
                .padding(.horizontal, 6)
                .padding(.top, 8)
                .padding(.bottom, actionBarInset)
            }

            if barIsVisible {
                actionBar.transition(.opacity)
            }
        }
        .overlay(alignment: .topTrailing) {
            if let stats = todoStats {
                todoBadge(stats)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .animation(.easeInOut(duration: 0.15), value: barIsVisible)
        .onHover { isHovering = $0 }
        .alert("New group", isPresented: $showNewGroupAlert) {
            TextField("Name", text: $newGroupName)
            Button("Create") { createGroupAndAssign() }
            Button("Cancel", role: .cancel) {}
        }
    }

    // MARK: - Todo badge

    private func todoBadge(_ stats: TodoParser.Stats) -> some View {
        let complete = stats.done == stats.total
        return Label("\(stats.done)/\(stats.total)", systemImage: complete ? "checklist.checked" : "checklist")
            .font(.system(size: 10, weight: .medium))
            .labelStyle(.titleAndIcon)
            .foregroundStyle(complete ? .green : textColor.opacity(0.75))
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(.ultraThinMaterial, in: Capsule())
            .padding(6)
    }

    // MARK: - Action bar

    private var actionBar: some View {
        HStack(spacing: 8) {
            if !isWhiteboard {
                iconButton(showMarkdownPreview ? "pencil" : "eye",
                           showMarkdownPreview ? "Edit" : "Markdown preview") {
                    showMarkdownPreview.toggle()
                }

                if !showMarkdownPreview {
                    Divider().frame(height: 13)
                    iconButton("bold", "Bold") { richController.toggleBold() }
                    iconButton("italic", "Italic") { richController.toggleItalic() }
                    iconButton("underline", "Unterstrichen") { richController.toggleUnderline() }
                    iconButton("eraser", "Formatierung entfernen") { richController.clearFormatting() }
                }

                Divider().frame(height: 13)
            }

            Button { showColorPopover = true } label: { Image(systemName: "paintpalette") }
                .popover(isPresented: $showColorPopover, arrowEdge: .bottom) {
                    ColorPickerPopover(colorHex: $note.colorHex)
                }
                .help("Color")

            Button { showGroupPopover = true } label: {
                Image(systemName: note.groupID == nil ? "folder" : "folder.fill")
            }
            .popover(isPresented: $showGroupPopover, arrowEdge: .bottom) { groupPopover }
            .help("Group")

            iconButton(note.isPinned ? "pin.fill" : "pin", note.isPinned ? "Nicht mehr anheften" : "Anheften") {
                note.isPinned.toggle()
                note.updatedAt = Date()
                try? modelContext.save()
                onPinToggled()
            }

            if aiSettings.isEnabled && !isWhiteboard {
                iconButton("sparkles", "AI research", action: onOpenAssistant)
            }

            Spacer(minLength: 2)

            if let onHideOthers {
                iconButton("rectangle.on.rectangle.slash", String(localized: "Hide other notes"), action: onHideOthers)
            }
            iconButton("eye.slash", "Hide", action: onHide)
            iconButton("trash", "Delete", action: onClose)
        }
        .buttonStyle(.plain)
        .font(.system(size: 12, weight: .medium))
        .foregroundStyle(textColor.opacity(0.7))
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(.ultraThinMaterial, in: Capsule())
        .padding(.horizontal, 8)
        .padding(.bottom, 8)
    }

    private func iconButton(_ icon: String, _ help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: icon) }
            .help(help)
    }

    // MARK: - Group popover

    private var groupPopover: some View {
        VStack(alignment: .leading, spacing: 2) {
            groupRow(title: "No group", isSelected: note.groupID == nil) { assign(groupID: nil) }
            if !groups.isEmpty { Divider() }
            ForEach(groups) { group in
                groupRow(title: group.name, isSelected: note.groupID == group.id) { assign(groupID: group.id) }
            }
            Divider()
            Button {
                showGroupPopover = false
                newGroupName = ""
                showNewGroupAlert = true
            } label: {
                Label("New group…", systemImage: "plus")
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
        }
        .padding(6)
        .frame(minWidth: 180)
    }

    private func groupRow(title: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(title).lineLimit(1)
                Spacer()
                if isSelected { Image(systemName: "checkmark") }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
    }

    // MARK: - Mutations

    private func assign(groupID: UUID?) {
        note.groupID = groupID
        note.updatedAt = Date()
        try? modelContext.save()
        showGroupPopover = false
        onGroupChanged()
    }

    private func createGroupAndAssign() {
        let name = newGroupName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        let group = NoteGroup(name: name, sortOrder: groups.count)
        modelContext.insert(group)
        assign(groupID: group.id)
    }
}

/// Palette swatches plus a system colour picker for a free choice.
private struct ColorPickerPopover: View {
    @Binding var colorHex: String
    private let columns = Array(repeating: GridItem(.fixed(26), spacing: 8), count: 4)

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            LazyVGrid(columns: columns, spacing: 8) {
                ForEach(NotePalette.presets, id: \.self) { hex in
                    Circle()
                        .fill(Color(hex: hex))
                        .frame(width: 26, height: 26)
                        .overlay(
                            Circle().stroke(Color.primary.opacity(colorHex == hex ? 0.9 : 0.15),
                                            lineWidth: colorHex == hex ? 2 : 1)
                        )
                        .onTapGesture { colorHex = hex }
                }
            }
            Divider()
            ColorPicker("Custom color", selection: Binding(
                get: { Color(hex: colorHex) },
                set: { colorHex = $0.toHex() }
            ))
            .font(.system(size: 12))
        }
        .padding(12)
        .frame(width: 180)
    }
}
