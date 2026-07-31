// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Jan Gehring
//
// This file is part of Pangea. See the LICENSE file for details.

import Foundation
import Observation

/// User-facing AI configuration. The global on/off switch gates *all* network
/// activity: when disabled, no note content ever leaves the device (spec §7).
@MainActor
@Observable
final class AISettings {
    var isEnabled: Bool { didSet { defaults.set(isEnabled, forKey: Keys.enabled) } }
    var embeddingModel: String { didSet { defaults.set(embeddingModel, forKey: Keys.embeddingModel) } }
    /// Configurable list of chat models the user can pick from in the chats.
    var chatModels: [String] { didSet { defaults.set(chatModels, forKey: Keys.chatModels) } }
    var debounceSeconds: Double { didSet { defaults.set(debounceSeconds, forKey: Keys.debounce) } }

    var defaultChatModel: String { chatModels.first ?? "anthropic/claude-3.5-sonnet" }
    /// IDs of research tools the assistant may use (opt-in, default none).
    var enabledResearchTools: Set<String> {
        didSet { defaults.set(Array(enabledResearchTools), forKey: Keys.tools) }
    }

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.isEnabled = defaults.bool(forKey: Keys.enabled)
        self.embeddingModel = defaults.string(forKey: Keys.embeddingModel) ?? "openai/text-embedding-3-small"
        if let models = defaults.stringArray(forKey: Keys.chatModels), !models.isEmpty {
            self.chatModels = models
        } else if let legacy = defaults.string(forKey: Keys.chatModel), !legacy.isEmpty {
            self.chatModels = [legacy] // migrate old single-model setting
        } else {
            self.chatModels = ["anthropic/claude-3.5-sonnet"]
        }
        self.debounceSeconds = (defaults.object(forKey: Keys.debounce) as? Double) ?? 2.5
        self.enabledResearchTools = Set(defaults.stringArray(forKey: Keys.tools) ?? [])
    }

    private enum Keys {
        static let enabled = "ai.enabled"
        static let embeddingModel = "ai.embeddingModel"
        static let chatModel = "ai.chatModel" // legacy single model (migration source)
        static let chatModels = "ai.chatModels"
        static let debounce = "ai.debounceSeconds"
        static let tools = "ai.enabledResearchTools"
    }

    /// Suggested models shown in the settings pickers (all user-editable).
    static let suggestedEmbeddingModels = [
        "openai/text-embedding-3-small",
        "openai/text-embedding-3-large",
        "baai/bge-m3"
    ]
    static let suggestedChatModels = [
        "anthropic/claude-3.5-sonnet",
        "openai/gpt-4o-mini",
        "google/gemini-flash-1.5"
    ]
}
