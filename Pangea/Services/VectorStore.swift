// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Jan Gehring
//
// This file is part of Pangea. See the LICENSE file for details.

import Foundation
import Accelerate

/// Local vector similarity search over note embeddings (spec §3.4).
enum VectorStore {
    /// Cosine similarity of two equal-length vectors, accelerated with vDSP.
    static func cosineSimilarity(_ a: [Float], _ b: [Float]) -> Float {
        guard a.count == b.count, !a.isEmpty else { return 0 }
        let n = vDSP_Length(a.count)
        var dot: Float = 0
        vDSP_dotpr(a, 1, b, 1, &dot, n)
        var sumSqA: Float = 0
        vDSP_svesq(a, 1, &sumSqA, n)
        var sumSqB: Float = 0
        vDSP_svesq(b, 1, &sumSqB, n)
        let denom = sqrt(sumSqA) * sqrt(sumSqB)
        return denom == 0 ? 0 : dot / denom
    }

    /// The `k` most similar candidates to `query`, highest score first.
    static func topK(
        query: [Float],
        candidates: [(id: UUID, vector: [Float])],
        k: Int
    ) -> [(id: UUID, score: Float)] {
        candidates
            .map { (id: $0.id, score: cosineSimilarity(query, $0.vector)) }
            .filter { $0.score.isFinite }
            .sorted { $0.score > $1.score }
            .prefix(k)
            .map { $0 }
    }
}

/// Serialises `[Float]` embeddings to/from `Data` for SwiftData storage.
enum EmbeddingCodec {
    static func data(from floats: [Float]) -> Data {
        floats.withUnsafeBufferPointer { Data(buffer: $0) }
    }

    static func floats(from data: Data) -> [Float] {
        let count = data.count / MemoryLayout<Float>.stride
        guard count > 0 else { return [] }
        var floats = [Float](repeating: 0, count: count)
        _ = floats.withUnsafeMutableBytes { data.copyBytes(to: $0) }
        return floats
    }
}
