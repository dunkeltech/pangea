// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Jan Gehring
//
// This file is part of Pangea. See the LICENSE file for details.

import Foundation
import AppKit

/// Miro OAuth configuration: the (non-secret) client id and the default board go
/// in UserDefaults; the client secret and tokens live in the Keychain.
enum MiroCredentials {
    private static var defaults: UserDefaults { ProfileManager.activeDefaults }

    /// Miro only accepts http(s) redirect URIs (no custom schemes), so we use a
    /// loopback redirect: the app runs a one-shot local server on this port and
    /// Miro redirects the browser back to it with the authorization code.
    static let redirectPort: UInt16 = 51703
    static let redirectURI = "http://localhost:51703/callback"

    static var clientID: String {
        get { defaults.string(forKey: "miro.clientID") ?? "" }
        set { defaults.set(newValue, forKey: "miro.clientID") }
    }
    static var clientSecret: String {
        get { KeychainStore.get(account: "miro-client-secret") ?? "" }
        set { KeychainStore.set(newValue, account: "miro-client-secret") }
    }
    /// The user's default board URL or id.
    static var boardRef: String {
        get { defaults.string(forKey: "miro.board") ?? "" }
        set { defaults.set(newValue, forKey: "miro.board") }
    }
}

/// Lets the user pick which browser opens the OAuth login (the default browser
/// isn't always the one they're signed into Miro with).
enum MiroBrowser {
    private static let key = "miro.browserBundleID"

    struct Option: Identifiable, Hashable {
        let id: String   // bundle identifier
        let name: String
    }

    /// Bundle id of the chosen browser; empty means the system default.
    static var selectedBundleID: String {
        get { UserDefaults.standard.string(forKey: key) ?? "" }
        set { UserDefaults.standard.set(newValue, forKey: key) }
    }

    /// Every installed app able to open web URLs, sorted by name.
    static func installed() -> [Option] {
        let probe = URL(string: "https://miro.com")!
        let urls = NSWorkspace.shared.urlsForApplications(toOpen: probe)
        var seen = Set<String>()
        var options: [Option] = []
        for url in urls {
            guard let id = Bundle(url: url)?.bundleIdentifier, seen.insert(id).inserted else { continue }
            let name = FileManager.default.displayName(atPath: url.path)
                .replacingOccurrences(of: ".app", with: "")
            options.append(Option(id: id, name: name))
        }
        return options.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// Application URL for the chosen browser, or nil to use the system default.
    static var selectedApplicationURL: URL? {
        let id = selectedBundleID
        guard !id.isEmpty else { return nil }
        return NSWorkspace.shared.urlForApplication(withBundleIdentifier: id)
    }
}

private struct MiroTokens: Codable {
    var accessToken: String
    var refreshToken: String
    var expiresAt: Date
    /// Treat as expired 60s early to avoid racing the boundary.
    var isValid: Bool { expiresAt.timeIntervalSinceNow > 60 }
}

enum MiroAuthError: LocalizedError {
    case notConfigured
    case notConnected
    case cancelled
    case server(String)

    var errorDescription: String? {
        switch self {
        case .notConfigured: return String(localized: "Please set your Miro client_id and client_secret in Settings first.")
        case .notConnected: return String(localized: "Not connected to Miro. Use “Connect to Miro” in Settings.")
        case .cancelled: return String(localized: "Sign-in cancelled.")
        case .server(let message): return String(localized: "Miro error: \(message)")
        }
    }
}

/// Runs the Miro OAuth 2.0 authorization-code flow with a loopback redirect and
/// vends a valid access token (refreshing when expired).
@MainActor
final class MiroAuth: NSObject, ObservableObject {
    @Published private(set) var isConnected: Bool

    private static let tokensAccount = "miro-tokens"
    private let tokenEndpoint = URL(string: "https://api.miro.com/v1/oauth/token")!

    override init() {
        isConnected = MiroAuth.loadTokens() != nil
        super.init()
    }

    var isConfigured: Bool { !MiroCredentials.clientID.isEmpty && !MiroCredentials.clientSecret.isEmpty }

    func connect() async throws {
        guard isConfigured else { throw MiroAuthError.notConfigured }
        let state = UUID().uuidString

        var components = URLComponents(string: "https://miro.com/oauth/authorize")!
        components.queryItems = [
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "client_id", value: MiroCredentials.clientID),
            URLQueryItem(name: "redirect_uri", value: MiroCredentials.redirectURI),
            URLQueryItem(name: "state", value: state)
        ]

        // Start the loopback listener first, then hand the login URL to the
        // browser; Miro redirects back to localhost with ?code=…&state=….
        let server = LoopbackOAuthServer(port: MiroCredentials.redirectPort)
        async let redirect = server.waitForRedirect()
        openInBrowser(components.url!)
        let items = try await redirect

        if let error = items.first(where: { $0.name == "error" })?.value {
            throw MiroAuthError.server(error)
        }
        guard items.first(where: { $0.name == "state" })?.value == state,
              let code = items.first(where: { $0.name == "code" })?.value else {
            throw MiroAuthError.server(String(localized: "Invalid response from the sign-in."))
        }

        let tokens = try await requestTokens([
            "grant_type": "authorization_code",
            "client_id": MiroCredentials.clientID,
            "client_secret": MiroCredentials.clientSecret,
            "code": code,
            "redirect_uri": MiroCredentials.redirectURI
        ])
        MiroAuth.saveTokens(tokens)
        isConnected = true
        NSApp.activate(ignoringOtherApps: true)
    }

    func disconnect() {
        KeychainStore.delete(account: MiroAuth.tokensAccount)
        isConnected = false
    }

    /// Opens the login URL in the user-selected browser, or the system default.
    private func openInBrowser(_ url: URL) {
        guard let appURL = MiroBrowser.selectedApplicationURL else {
            NSWorkspace.shared.open(url)
            return
        }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        NSWorkspace.shared.open([url], withApplicationAt: appURL, configuration: configuration)
    }

    /// A currently valid access token, refreshing if needed.
    func validAccessToken() async throws -> String {
        guard let tokens = MiroAuth.loadTokens() else { throw MiroAuthError.notConnected }
        if tokens.isValid { return tokens.accessToken }
        let refreshed = try await requestTokens([
            "grant_type": "refresh_token",
            "client_id": MiroCredentials.clientID,
            "client_secret": MiroCredentials.clientSecret,
            "refresh_token": tokens.refreshToken
        ])
        MiroAuth.saveTokens(refreshed)
        return refreshed.accessToken
    }

    // MARK: - Token endpoint

    private func requestTokens(_ params: [String: String]) async throws -> MiroTokens {
        var request = URLRequest(url: tokenEndpoint)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        var body = URLComponents()
        body.queryItems = params.map { URLQueryItem(name: $0.key, value: $0.value) }
        request.httpBody = body.percentEncodedQuery?.data(using: .utf8)

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw MiroAuthError.server(String(data: data, encoding: .utf8) ?? String(localized: "Token request failed."))
        }
        struct TokenResponse: Decodable {
            let access_token: String
            let refresh_token: String
            let expires_in: Double
        }
        let decoded = try JSONDecoder().decode(TokenResponse.self, from: data)
        return MiroTokens(
            accessToken: decoded.access_token,
            refreshToken: decoded.refresh_token,
            expiresAt: Date().addingTimeInterval(decoded.expires_in)
        )
    }

    // MARK: - Token persistence (Keychain)

    private static func loadTokens() -> MiroTokens? {
        guard let string = KeychainStore.get(account: tokensAccount),
              let data = string.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(MiroTokens.self, from: data)
    }

    private static func saveTokens(_ tokens: MiroTokens) {
        guard let data = try? JSONEncoder().encode(tokens),
              let string = String(data: data, encoding: .utf8) else { return }
        KeychainStore.set(string, account: tokensAccount)
    }
}
