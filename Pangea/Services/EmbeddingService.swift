// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Jan Gehring
//
// This file is part of Pangea. See the LICENSE file for details.

import Foundation
import SwiftData

/// Generates and stores note embeddings via OpenRouter.
///
/// Embeds **while typing** (debounced) once AI is enabled; skips notes whose
/// content hasn't changed; re-embeds everything when the embedding model changes
/// (a new model produces incompatible vectors). No requests when AI is off.
@MainActor
final class EmbeddingService {
    private let modelContext: ModelContext
    private let settings: AISettings
    private let client: OpenRouterClient
    private var pending: [UUID: Task<Void, Never>] = [:]

    init(modelContext: ModelContext, settings: AISettings, client: OpenRouterClient) {
        self.modelContext = modelContext
        self.settings = settings
        self.client = client
    }

    /// Debounced embedding request for a note being edited.
    func scheduleEmbedding(for note: Note) {
        guard settings.isEnabled else { return }
        let id = note.id
        pending[id]?.cancel()
        let delay = settings.debounceSeconds
        pending[id] = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(max(0, delay) * 1_000_000_000))
            guard !Task.isCancelled else { return }
            await self?.embedIfNeeded(noteID: id)
            self?.pending[id] = nil
        }
    }

    /// Re-embeds every note (used after an embedding-model change).
    func reembedAll() async {
        guard settings.isEnabled else { return }
        let notes = (try? modelContext.fetch(FetchDescriptor<Note>())) ?? []
        for note in notes {
            await embedIfNeeded(noteID: note.id)
        }
    }

    func cancelAll() {
        pending.values.forEach { $0.cancel() }
        pending.removeAll()
    }

    private func embedIfNeeded(noteID: UUID) async {
        guard settings.isEnabled else { return }
        guard let note = fetchNote(id: noteID) else { return }

        let content = note.content
        guard !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }

        let hash = ContentHash.of(content)
        let model = settings.embeddingModel
        guard EmbeddingDecision.needsReembed(
            contentHash: hash, model: model,
            storedHash: note.embeddingHash, storedModel: note.embeddingModel
        ) else { return }

        do {
            let vectors = try await client.embeddings(texts: [content], model: model)
            guard let vector = vectors.first, let refreshed = fetchNote(id: noteID) else { return }
            // Only persist if the content still matches what we embedded.
            guard ContentHash.of(refreshed.content) == hash else { return }
            refreshed.embedding = EmbeddingCodec.data(from: vector)
            refreshed.embeddingModel = model
            refreshed.embeddingHash = hash
            try? modelContext.save()
        } catch {
            // Transient failure: leave state untouched, retry on next edit.
        }
    }

    private func fetchNote(id: UUID) -> Note? {
        let descriptor = FetchDescriptor<Note>(predicate: #Predicate { $0.id == id })
        return try? modelContext.fetch(descriptor).first
    }
}

/// Pure decision: does a note need (re-)embedding?
enum EmbeddingDecision {
    static func needsReembed(
        contentHash: String,
        model: String,
        storedHash: String?,
        storedModel: String?
    ) -> Bool {
        storedHash != contentHash || storedModel != model
    }
}
