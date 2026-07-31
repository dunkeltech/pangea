// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Jan Gehring
//
// This file is part of Pangea. See the LICENSE file for details.

import SwiftUI
import SwiftData

/// RAG chat: ask questions, stream grounded answers, restrict the knowledge base
/// to selected groups (spec §5.3).
struct ChatView: View {
    let chatService: ChatService
    var onClose: () -> Void

    @Query(sort: [SortDescriptor(\NoteGroup.sortOrder), SortDescriptor(\NoteGroup.name)])
    private var groups: [NoteGroup]

    @State private var messages: [ChatMessageVM] = []
    @State private var input = ""
    @State private var selectedGroups: Set<UUID> = []
    @State private var isStreaming = false
    @State private var selectedModel = ""
    @FocusState private var inputFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            transcript
            Divider()
            inputBar
        }
        .frame(minWidth: 420, minHeight: 480)
        .background(.ultraThinMaterial)
        .onExitCommand(perform: onClose)
        .onAppear {
            if selectedModel.isEmpty { selectedModel = chatService.chatModels.first ?? "" }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { inputFocused = true }
        }
    }

    private var header: some View {
        HStack {
            Text("Chat with your notes").font(.headline)
            Spacer()
            if chatService.chatModels.count > 1 {
                Picker("", selection: $selectedModel) {
                    ForEach(chatService.chatModels, id: \.self) { Text($0).tag($0) }
                }
                .labelsHidden()
                .fixedSize()
            }
            Menu {
                Button {
                    selectedGroups.removeAll()
                } label: {
                    Label("All notes", systemImage: selectedGroups.isEmpty ? "checkmark" : "")
                }
                if !groups.isEmpty { Divider() }
                ForEach(groups) { group in
                    Button {
                        toggle(group.id)
                    } label: {
                        Label(group.name, systemImage: selectedGroups.contains(group.id) ? "checkmark" : "")
                    }
                }
            } label: {
                Label(knowledgeBaseLabel, systemImage: "books.vertical")
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
        }
        .padding(12)
    }

    private var transcript: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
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

    private func messageRow(_ message: ChatMessageVM) -> some View {
        VStack(alignment: message.role == .user ? .trailing : .leading, spacing: 4) {
            Text(message.text.isEmpty && isStreaming ? "…" : message.text)
                .textSelection(.enabled)
                .padding(10)
                .background(message.role == .user ? Color.accentColor.opacity(0.15) : Color.secondary.opacity(0.12))
                .clipShape(RoundedRectangle(cornerRadius: 10))
            if !message.sources.isEmpty {
                Text("Sources: \(message.sources.joined(separator: " · "))")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            if let tokens = message.tokenInfo {
                Text(tokens)
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
        }
        .frame(maxWidth: .infinity, alignment: message.role == .user ? .trailing : .leading)
    }

    private var inputBar: some View {
        HStack(spacing: 8) {
            TextField("Ask a question…", text: $input, axis: .vertical)
                .textFieldStyle(.roundedBorder)
                .lineLimit(1...4)
                .focused($inputFocused)
                .onSubmit(send)
            Button(action: send) {
                Image(systemName: "paperplane.fill")
            }
            .disabled(input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isStreaming)
        }
        .padding(12)
    }

    private var knowledgeBaseLabel: String {
        selectedGroups.isEmpty ? "All notes" : "\(selectedGroups.count) group(s)"
    }

    private func toggle(_ id: UUID) {
        if selectedGroups.contains(id) { selectedGroups.remove(id) } else { selectedGroups.insert(id) }
    }

    private func send() {
        let question = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty, !isStreaming else { return }
        input = ""
        messages.append(ChatMessageVM(role: .user, text: question))
        let answerIndex = messages.count
        messages.append(ChatMessageVM(role: .assistant, text: ""))
        isStreaming = true

        Task {
            do {
                let model = selectedModel.isEmpty ? (chatService.chatModels.first ?? "") : selectedModel
                let answer = try await chatService.ask(question: question, groupFilter: selectedGroups, model: model)
                if messages.indices.contains(answerIndex) {
                    messages[answerIndex].sources = answer.sources.map { NoteSearch.snippet(for: $0.content) }
                }
                for try await event in answer.stream {
                    guard messages.indices.contains(answerIndex) else { continue }
                    switch event {
                    case let .delta(text):
                        messages[answerIndex].text += text
                    case .status:
                        break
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

private struct ChatMessageVM: Identifiable {
    enum Role { case user, assistant }
    let id = UUID()
    let role: Role
    var text: String
    var sources: [String] = []
    var tokenInfo: String?
}
