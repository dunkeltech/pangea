// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Jan Gehring
//
// This file is part of Pangea. See the LICENSE file for details.

import XCTest
@testable import Pangea

final class VectorStoreTests: XCTestCase {
    func testCosineIdenticalIsOne() {
        let v: [Float] = [1, 2, 3, 4]
        XCTAssertEqual(VectorStore.cosineSimilarity(v, v), 1.0, accuracy: 1e-5)
    }

    func testCosineOrthogonalIsZero() {
        XCTAssertEqual(VectorStore.cosineSimilarity([1, 0], [0, 1]), 0.0, accuracy: 1e-6)
    }

    func testCosineMismatchedLengthsSafe() {
        XCTAssertEqual(VectorStore.cosineSimilarity([1, 2, 3], [1, 2]), 0)
    }

    func testTopKRanksBySimilarity() {
        let query: [Float] = [1, 0]
        let a = UUID(), b = UUID(), c = UUID()
        let candidates: [(id: UUID, vector: [Float])] = [
            (a, [0, 1]),      // orthogonal → 0
            (b, [1, 0]),      // identical → 1
            (c, [0.7, 0.7])   // 45° → ~0.707
        ]
        let ranked = VectorStore.topK(query: query, candidates: candidates, k: 2)
        XCTAssertEqual(ranked.map(\.id), [b, c])
    }
}

final class EmbeddingCodecTests: XCTestCase {
    func testRoundTrip() {
        let original: [Float] = [0.1, -2.5, 3.14159, 0, 100]
        let restored = EmbeddingCodec.floats(from: EmbeddingCodec.data(from: original))
        XCTAssertEqual(restored, original)
    }
}

final class EmbeddingDecisionTests: XCTestCase {
    func testUnchangedContentAndModelSkips() {
        XCTAssertFalse(EmbeddingDecision.needsReembed(
            contentHash: "abc", model: "m1", storedHash: "abc", storedModel: "m1"))
    }
    func testChangedContentReembeds() {
        XCTAssertTrue(EmbeddingDecision.needsReembed(
            contentHash: "xyz", model: "m1", storedHash: "abc", storedModel: "m1"))
    }
    func testChangedModelReembeds() {
        XCTAssertTrue(EmbeddingDecision.needsReembed(
            contentHash: "abc", model: "m2", storedHash: "abc", storedModel: "m1"))
    }
    func testNeverEmbeddedReembeds() {
        XCTAssertTrue(EmbeddingDecision.needsReembed(
            contentHash: "abc", model: "m1", storedHash: nil, storedModel: nil))
    }
}

final class SSETests: XCTestCase {
    func testExtractsContentDelta() {
        let line = #"data: {"choices":[{"delta":{"content":"Hallo"}}]}"#
        XCTAssertEqual(SSE.contentDelta(fromLine: line), "Hallo")
    }
    func testDoneMarker() {
        XCTAssertTrue(SSE.isDone("data: [DONE]"))
        XCTAssertNil(SSE.contentDelta(fromLine: "data: [DONE]"))
    }
    func testNonDataLineIgnored() {
        XCTAssertNil(SSE.contentDelta(fromLine: ": keep-alive"))
        XCTAssertNil(SSE.payload(of: "event: message"))
    }
    func testDeltaWithoutContentIsNil() {
        let line = #"data: {"choices":[{"delta":{"role":"assistant"}}]}"#
        XCTAssertNil(SSE.contentDelta(fromLine: line))
    }

    func testUsageParsing() {
        let line = #"data: {"choices":[],"usage":{"prompt_tokens":42,"completion_tokens":8}}"#
        let usage = SSE.usage(fromLine: line)
        XCTAssertEqual(usage?.prompt, 42)
        XCTAssertEqual(usage?.completion, 8)
    }

    func testUsageAbsentIsNil() {
        XCTAssertNil(SSE.usage(fromLine: #"data: {"choices":[{"delta":{"content":"x"}}]}"#))
    }
}

final class PromptBuilderTests: XCTestCase {
    func testIncludesNumberedContextAndQuestion() {
        let notes = [
            Note(content: "Milch kaufen", positionX: 0, positionY: 0),
            Note(content: "Pangea Release", positionX: 0, positionY: 0)
        ]
        let messages = PromptBuilder.build(question: "Was steht an?", context: notes)
        XCTAssertEqual(messages.first?.role, "system")
        XCTAssertTrue(messages.first?.content.contains("[1] Milch kaufen") ?? false)
        XCTAssertTrue(messages.first?.content.contains("[2] Pangea Release") ?? false)
        XCTAssertEqual(messages.last?.role, "user")
        XCTAssertEqual(messages.last?.content, "Was steht an?")
    }

    func testEmptyContextStatesSo() {
        let messages = PromptBuilder.build(question: "Hi", context: [])
        XCTAssertTrue(messages.first?.content.contains("no relevant notes") ?? false)
    }
}

final class BackoffTests: XCTestCase {
    func testDelayGrowsAndStaysInBounds() {
        for attempt in 1...4 {
            let d = BackoffPolicy.delay(attempt: attempt)
            let minExpected = pow(2.0, Double(attempt)) * 0.5
            XCTAssertGreaterThanOrEqual(d, minExpected)
            XCTAssertLessThanOrEqual(d, minExpected + 0.5)
        }
    }
}

final class OpenRouterConfigTests: XCTestCase {
    func testEmbeddingsThrowsWhenNoKey() async {
        // No key configured → must not attempt a network call.
        let client = OpenRouterClient(apiKey: { nil })
        do {
            _ = try await client.embeddings(texts: ["x"], model: "m")
            XCTFail("expected notConfigured")
        } catch let error as OpenRouterError {
            guard case .notConfigured = error else { return XCTFail("wrong error") }
        } catch {
            XCTFail("unexpected error: \(error)")
        }
    }
}
