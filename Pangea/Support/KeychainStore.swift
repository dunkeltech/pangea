// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Jan Gehring
//
// This file is part of Pangea. See the LICENSE file for details.

import Foundation
import Security

/// Stores secrets (API keys, OAuth tokens) in the macOS Keychain — never in
/// UserDefaults or plaintext (spec §7). Keyed by `account` within one service.
enum KeychainStore {
    private static let service = "tech.dunkel.pangea"

    /// Accounts are namespaced by the active profile so secrets don't leak
    /// across profiles (the default profile uses no prefix → legacy items).
    private static func scoped(_ account: String) -> String {
        ProfileManager.activeKeychainPrefix + account
    }

    // MARK: - Generic account-keyed storage

    @discardableResult
    static func set(_ value: String, account: String) -> Bool {
        let base: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: scoped(account)
        ]
        SecItemDelete(base as CFDictionary)

        guard !value.isEmpty else { return true } // empty = just cleared
        var add = base
        add[kSecValueData as String] = Data(value.utf8)
        return SecItemAdd(add as CFDictionary, nil) == errSecSuccess
    }

    static func get(account: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: scoped(account),
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func delete(account: String) {
        let base: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: scoped(account)
        ]
        SecItemDelete(base as CFDictionary)
    }

    /// Removes every item whose account starts with `prefix` (a profile's items).
    /// Never wipes the default profile (empty prefix).
    static func deleteAll(prefix: String) {
        guard !prefix.isEmpty else { return }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecReturnAttributes as String: true,
            kSecMatchLimit as String: kSecMatchLimitAll
        ]
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let items = result as? [[String: Any]] else { return }
        for item in items {
            guard let account = item[kSecAttrAccount as String] as? String, account.hasPrefix(prefix) else { continue }
            SecItemDelete([
                kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: service,
                kSecAttrAccount as String: account
            ] as CFDictionary)
        }
    }

    // MARK: - OpenRouter API key

    private static let apiKeyAccount = "openrouter-api-key"

    @discardableResult
    static func setAPIKey(_ key: String) -> Bool { set(key, account: apiKeyAccount) }
    static func apiKey() -> String? { get(account: apiKeyAccount) }
    static var hasAPIKey: Bool { apiKey()?.isEmpty == false }
}
