// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Jan Gehring
//
// This file is part of Pangea. See the LICENSE file for details.

import WebKit

/// Manages the persistent web session used by the Google-Doc embed WebViews
/// (`WKWebsiteDataStore.default()`), so the user can sign out and switch account.
@MainActor
enum EmbedWebSession {
    /// Clears all stored cookies/website data of the embed WebViews. Existing
    /// open previews reflect it after a reload; the next open prompts a login.
    static func signOut() async {
        let types = WKWebsiteDataStore.allWebsiteDataTypes()
        await WKWebsiteDataStore.default().removeData(ofTypes: types, modifiedSince: .distantPast)
    }
}
