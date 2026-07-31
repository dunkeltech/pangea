// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Jan Gehring
//
// This file is part of Pangea. See the LICENSE file for details.

import Foundation
import SwiftData

enum AIError: Error, LocalizedError {
    case disabled
    var errorDescription: String? { "KI ist deaktiviert." }
}

/// RAG orchestration: embed the question, find the most relevant notes in the
/// chosen knowledge base, then stream a grounded answer (spec §5.3).
@MainActor
final class ChatService {
    private let modelContext: ModelContext
    private let settings: AISettings
    private let client: OpenRouterClient

    init(modelContext: ModelContext, settings: AISettings, client: OpenRouterClient) {
        self.modelContext = modelContext
        self.settings = settings
        self.client = client
    }

    struct Answer {
        let stream: AsyncThrowingStream<ChatStreamEvent, Error>
        let sources: [Note]
    }

    /// Available chat models for the picker.
    var chatModels: [String] { settings.chatModels }

    /// - Parameters:
    ///   - groupFilter: nil/empty → all notes; otherwise only these groups.
    ///   - model: chat model to answer with (from the picker).
    func ask(question: String, groupFilter: Set<UUID>?, model: String) async throws -> Answer {
        guard settings.isEnabled else { throw AIError.disabled }

        let embeddingModel = settings.embeddingModel
        let notes = knowledgeBase(groupFilter: groupFilter)

        // Only notes embedded with the *current* model are comparable.
        let candidates: [(id: UUID, vector: [Float], note: Note)] = notes.compactMap { note in
            guard let data = note.embedding, note.embeddingModel == embeddingModel else { return nil }
            return (note.id, EmbeddingCodec.floats(from: data), note)
        }

        let queryVector = try await client.embeddings(texts: [question], model: embeddingModel).first ?? []
        let ranked = VectorStore.topK(
            query: queryVector,
            candidates: candidates.map { ($0.id, $0.vector) },
            k: 5
        )
        let sources = ranked.compactMap { rank in candidates.first { $0.id == rank.id }?.note }

        let messages = PromptBuilder.build(question: question, context: sources)
        let stream = client.chatCompletionStream(messages: messages, model: model)
        return Answer(stream: stream, sources: sources)
    }

    private func knowledgeBase(groupFilter: Set<UUID>?) -> [Note] {
        let all = (try? modelContext.fetch(FetchDescriptor<Note>())) ?? []
        guard let groupFilter, !groupFilter.isEmpty else { return all }
        return all.filter { note in
            guard let gid = note.groupID else { return false }
            return groupFilter.contains(gid)
        }
    }
}
