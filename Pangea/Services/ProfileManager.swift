// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Jan Gehring
//
// This file is part of Pangea. See the LICENSE file for details.

import Foundation
import AppKit

/// A profile is an isolated instance: its own notes/whiteboards (SwiftData store),
/// KI settings and integrations (UserDefaults suite + Keychain namespace).
struct Profile: Codable, Identifiable, Equatable, Hashable {
    var id: String   // "default" (legacy locations) or a UUID string
    var name: String
}

/// Manages the profile list + the active profile. The list and active id live in
/// the **standard** UserDefaults (global); everything a profile owns is resolved
/// from its id. The resolution accessors are `nonisolated` so `KeychainStore` and
/// the SwiftData setup can use them from any context (the active id only changes
/// via a relaunch, so it's effectively constant per run).
@MainActor
final class ProfileManager: ObservableObject {
    static let shared = ProfileManager()

    nonisolated static let defaultID = "default"
    nonisolated private static let suitePrefix = "tech.dunkel.pangea.profile."
    nonisolated private static let profilesKey = "profiles"
    nonisolated private static let activeKey = "activeProfileID"

    @Published private(set) var profiles: [Profile]

    /// The active profile's id (constant per run; changing it relaunches).
    var currentID: String { Self.activeID }
    var current: Profile { profiles.first { $0.id == currentID } ?? profiles.first! }

    init() {
        var loaded = Self.loadProfiles()
        if loaded.isEmpty {
            loaded = [Profile(id: Self.defaultID, name: String(localized: "Default"))]
            Self.saveProfiles(loaded)
        }
        profiles = loaded
    }

    // MARK: - Nonisolated resolution (safe from any thread)

    nonisolated static var activeID: String {
        UserDefaults.standard.string(forKey: activeKey) ?? defaultID
    }

    /// The active profile's UserDefaults (KI settings + integrations).
    nonisolated static var activeDefaults: UserDefaults {
        resolveDefaults(activeID)
    }

    nonisolated static func resolveDefaults(_ id: String) -> UserDefaults {
        id == defaultID ? .standard : (UserDefaults(suiteName: suitePrefix + id) ?? .standard)
    }

    /// Keychain account prefix for the active profile ("" for the default one).
    nonisolated static var activeKeychainPrefix: String { keychainPrefix(for: activeID) }

    nonisolated static func keychainPrefix(for id: String) -> String {
        id == defaultID ? "" : "\(id)/"
    }

    /// SwiftData store URL for the active profile (nil = default store location).
    nonisolated static var activeStoreURL: URL? {
        storeURL(activeID)
    }

    nonisolated static func storeURL(_ id: String) -> URL? {
        guard id != defaultID else { return nil }
        guard let base = try? FileManager.default.url(
            for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true
        ) else { return nil }
        let dir = base.appendingPathComponent("Pangea/Profiles/\(id)", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("Pangea.store")
    }

    // MARK: - Management

    @discardableResult
    func create(name: String) -> Profile {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let profile = Profile(id: UUID().uuidString, name: trimmed.isEmpty ? String(localized: "New profile") : trimmed)
        profiles.append(profile)
        Self.saveProfiles(profiles)
        return profile
    }

    func rename(id: String, name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let index = profiles.firstIndex(where: { $0.id == id }) else { return }
        profiles[index].name = trimmed
        Self.saveProfiles(profiles)
    }

    var canDeleteCurrent: Bool { profiles.count > 1 }

    /// Deletes a profile and all its data. The active or last profile can't go.
    func delete(id: String) {
        guard id != currentID, profiles.count > 1,
              let index = profiles.firstIndex(where: { $0.id == id }) else { return }
        if let url = Self.storeURL(id) {
            try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
        }
        UserDefaults.standard.removeSuite(named: Self.suitePrefix + id)
        KeychainStore.deleteAll(prefix: "\(id)/")
        profiles.remove(at: index)
        Self.saveProfiles(profiles)
    }

    /// Switches the active profile and relaunches so everything rebuilds cleanly.
    func switchTo(id: String) {
        guard id != currentID, profiles.contains(where: { $0.id == id }) else { return }
        UserDefaults.standard.set(id, forKey: Self.activeKey)
        relaunch()
    }

    private func relaunch() {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: configuration) { app, _ in
            Task { @MainActor in
                if app != nil {
                    NSApp.terminate(nil)
                } else {
                    let alert = NSAlert()
                    alert.messageText = String(localized: "Please restart Pangea")
                    alert.informativeText = String(localized: "The profile was switched. Quit Pangea and open it again.")
                    alert.runModal()
                }
            }
        }
    }

    // MARK: - Persistence (global standard defaults)

    private static func loadProfiles() -> [Profile] {
        guard let data = UserDefaults.standard.data(forKey: profilesKey),
              let list = try? JSONDecoder().decode([Profile].self, from: data) else { return [] }
        return list
    }

    private static func saveProfiles(_ profiles: [Profile]) {
        if let data = try? JSONEncoder().encode(profiles) {
            UserDefaults.standard.set(data, forKey: profilesKey)
        }
    }
}
