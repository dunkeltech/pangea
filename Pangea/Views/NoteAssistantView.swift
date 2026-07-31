// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Jan Gehring
//
// This file is part of Pangea. See the LICENSE file for details.

import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// An action offered on each finished AI answer (e.g. insert into note, save as note).
struct AssistantAnswerAction: Identifiable {
    let id = UUID()
    let title: String
    let systemImage: String
    let handler: (String) -> Void
}

/// Research assistant chat. Works note-scoped (context = a note) or general
/// (context = nil): streaming answers with web search, tools, image/PDF
/// attachments and model choice; each answer offers configurable actions.
struct AssistantView: View {
    let service: NoteAssistantService
    /// Live context for the system prompt: a note's content, or nil = general.
    var contextProvider: () -> String?
    /// Per-answer buttons (e.g. "Insert into note", "Save as note").
    var answerActions: [AssistantAnswerAction]

    @State private var messages: [AssistantMessage] = []
    @State private var input = ""
    @State private var isStreaming = false
    @State private var webSearch = true
    @State private var selectedModel = ""
    @State private var attachments: [ChatAttachment] = []
    @State private var isDropTargeted = false
    @State private var inputHeight: CGFloat = 26

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            transcript
            Divider()
            inputArea
        }
        .frame(minWidth: 460, minHeight: 540)
        .overlay {
            if isDropTargeted {
                RoundedRectangle(cornerRadius: 8).strokeBorder(Color.accentColor, lineWidth: 3).padding(4)
            }
        }
        .onDrop(of: [.fileURL, .pdf, .image], isTargeted: $isDropTargeted) { providers in
            addAttachments(from: providers); return true
        }
        .onPasteCommand(of: [.fileURL, .pdf, .png, .jpeg, .tiff, .image]) { providers in
            addAttachments(from: providers)
        }
        .onAppear {
            if selectedModel.isEmpty { selectedModel = service.chatModels.first ?? "" }
        }
    }

    /// Pastes an image/PDF from the clipboard as an attachment; returns whether
    /// it was handled (so the text view skips a text paste).
    @discardableResult
    private func pasteAttachmentFromClipboard() -> Bool {
        let loaded = AttachmentLoader.loadFromPasteboard()
        guard !loaded.isEmpty else { return false }
        attachments.append(contentsOf: loaded)
        return true
    }

    private var header: some View {
        HStack {
            Label("AI research", systemImage: "sparkles").font(.headline)
            Spacer()
            if service.chatModels.count > 1 {
                Picker("", selection: $selectedModel) {
                    ForEach(service.chatModels, id: \.self) { Text($0).tag($0) }
                }
                .labelsHidden()
                .fixedSize()
            }
            Toggle(isOn: $webSearch) { Label("Web search", systemImage: "globe") }
                .toggleStyle(.switch)
                .controlSize(.small)
        }
        .padding(12)
    }

    private var transcript: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    if messages.isEmpty {
                        Text("Write an instruction – the note is included as context. "
                             + "You can attach images/PDFs (paperclip, paste, or drag & drop).")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .padding(.top, 8)
                    }
                    ForEach(messages) { message in
                        messageRow(message).id(message.id)
                    }
                }
                .padding(14)
            }
            .onChange(of: messages.last?.text) { _, _ in
                if let last = messages.last { proxy.scrollTo(last.id, anchor: .bottom) }
            }
        }
    }

    private func messageRow(_ message: AssistantMessage) -> some View {
        VStack(alignment: message.role == .user ? .trailing : .leading, spacing: 4) {
            if !message.activity.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(Array(message.activity.enumerated()), id: \.offset) { _, line in
                        Text(line).font(.caption2).foregroundStyle(.secondary)
                    }
                }
            }
            if !message.attachments.isEmpty {
                HStack(spacing: 6) {
                    ForEach(message.attachments) { attachment in
                        attachmentChip(attachment, removable: false)
                    }
                }
            }
            Group {
                if message.role == .assistant {
                    if message.text.isEmpty && isStreaming {
                        Text("…")
                    } else {
                        MarkdownView(markdown: message.text)
                    }
                } else {
                    Text(message.text).textSelection(.enabled)
                }
            }
            .padding(10)
            .background(message.role == .user ? Color.accentColor.opacity(0.15) : Color.secondary.opacity(0.12))
            .clipShape(RoundedRectangle(cornerRadius: 10))

            if let tokens = message.tokenInfo {
                Text(tokens).font(.caption2).foregroundStyle(.tertiary)
            }
            if message.role == .assistant, !message.text.isEmpty, !isStreaming {
                HStack(spacing: 12) {
                    ForEach(answerActions) { action in
                        Button { action.handler(message.text) } label: {
                            Label(action.title, systemImage: action.systemImage)
                        }
                        .buttonStyle(.borderless)
                    }
                }
                .font(.caption)
            }
        }
        .frame(maxWidth: .infinity, alignment: message.role == .user ? .trailing : .leading)
    }

    private var inputArea: some View {
        VStack(spacing: 6) {
            if !attachments.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(attachments) { attachment in
                            attachmentChip(attachment, removable: true)
                        }
                    }
                }
            }
            HStack(spacing: 8) {
                Button { openFilePicker() } label: { Image(systemName: "paperclip") }
                    .help("Attach image or PDF")
                Button { pasteFromClipboard() } label: { Image(systemName: "doc.on.clipboard") }
                    .help("Paste from the clipboard")
                AssistantInput(
                    text: $input,
                    placeholder: "Instruction for the AI…",
                    onSend: send,
                    onPasteAttachment: pasteAttachmentFromClipboard,
                    onHeightChange: { inputHeight = $0 }
                )
                .frame(height: min(max(26, inputHeight), 120))
                .padding(.horizontal, 4)
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(.secondary.opacity(0.3)))
                Button(action: send) { Image(systemName: "paperplane.fill") }
                    .disabled((input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && attachments.isEmpty) || isStreaming)
            }
        }
        .padding(12)
    }

    private func attachmentChip(_ attachment: ChatAttachment, removable: Bool) -> some View {
        HStack(spacing: 6) {
            if attachment.kind == .image, let image = NSImage(data: attachment.data) {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .frame(width: 32, height: 32)
                    .clipShape(RoundedRectangle(cornerRadius: 5))
            } else {
                Image(systemName: "doc.richtext").font(.title3)
            }
            Text(attachment.filename)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: 120)
            if removable {
                Button { attachments.removeAll { $0.id == attachment.id } } label: {
                    Image(systemName: "xmark.circle.fill")
                }
                .buttonStyle(.plain)
            }
        }
        .font(.caption)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(Color.secondary.opacity(0.15), in: RoundedRectangle(cornerRadius: 8))
    }

    // MARK: - Attachments

    private func addAttachments(from providers: [NSItemProvider]) {
        Task {
            let loaded = await AttachmentLoader.load(from: providers)
            attachments.append(contentsOf: loaded)
        }
    }

    private func openFilePicker() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [.pdf, .png, .jpeg, .gif, .image]
        if panel.runModal() == .OK {
            attachments.append(contentsOf: panel.urls.compactMap { ChatAttachment.load(url: $0) })
        }
    }

    private func pasteFromClipboard() {
        attachments.append(contentsOf: AttachmentLoader.loadFromPasteboard())
    }

    // MARK: - Send

    private func send() {
        let instruction = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !instruction.isEmpty || !attachments.isEmpty, !isStreaming else { return }
        input = ""
        let sent = attachments
        attachments = []

        messages.append(AssistantMessage(role: .user, text: instruction, attachments: sent))
        let turns = messages.map {
            AssistantTurn(role: $0.role == .user ? "user" : "assistant", text: $0.text, attachments: $0.attachments)
        }
        let answerIndex = messages.count
        messages.append(AssistantMessage(role: .assistant, text: ""))
        isStreaming = true
        let model = selectedModel.isEmpty ? (service.chatModels.first ?? "") : selectedModel

        Task {
            do {
                let stream = try service.respond(noteContent: contextProvider(), turns: turns, webSearch: webSearch, model: model)
                for try await event in stream {
                    guard messages.indices.contains(answerIndex) else { continue }
                    switch event {
                    case let .delta(text):
                        messages[answerIndex].text += text
                    case let .status(line):
                        messages[answerIndex].activity.append(line)
                    case let .usage(prompt, completion):
                        messages[answerIndex].tokenInfo = String(localized: "\(prompt + completion) tokens (\(prompt) prompt + \(completion) completion)")
                    }
                }
            } catch {
                if messages.indices.contains(answerIndex) {
                    messages[answerIndex].text = "⚠️ " + error.localizedDescription
                }
            }
            isStreaming = false
        }
    }
}

private struct AssistantMessage: Identifiable {
    enum Role { case user, assistant }
    let id = UUID()
    let role: Role
    var text: String
    var attachments: [ChatAttachment] = []
    var activity: [String] = []
    var tokenInfo: String?
}
