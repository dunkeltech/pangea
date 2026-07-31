// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Jan Gehring
//
// This file is part of Pangea. See the LICENSE file for details.

import Foundation
import AppKit
import CryptoKit

/// Google OAuth configuration: the client id lives in UserDefaults, the client
/// secret in the Keychain. Uses the loopback redirect + PKCE flow for a
/// "Desktop app" OAuth client.
enum GoogleCredentials {
    private static var defaults: UserDefaults { ProfileManager.activeDefaults }

    static let redirectPort: UInt16 = 51704
    static let redirectURI = "http://localhost:51704/callback"
    static let scope = "https://www.googleapis.com/auth/drive.readonly"

    static var clientID: String {
        get { defaults.string(forKey: "google.clientID") ?? "" }
        set { defaults.set(newValue, forKey: "google.clientID") }
    }
    static var clientSecret: String {
        get { KeychainStore.get(account: "google-client-secret") ?? "" }
        set { KeychainStore.set(newValue, account: "google-client-secret") }
    }
}

private struct GoogleTokens: Codable {
    var accessToken: String
    var refreshToken: String
    var expiresAt: Date
    var isValid: Bool { expiresAt.timeIntervalSinceNow > 60 }
}

enum GoogleAuthError: LocalizedError {
    case notConfigured
    case notConnected
    case cancelled
    case server(String)

    var errorDescription: String? {
        switch self {
        case .notConfigured: return String(localized: "Please set your Google client_id and client_secret in Settings first.")
        case .notConnected: return String(localized: "Not connected to Google. Use “Connect to Google” in Settings.")
        case .cancelled: return String(localized: "Sign-in cancelled.")
        case .server(let message): return String(localized: "Google error: \(message)")
        }
    }
}

/// Runs the Google OAuth 2.0 authorization-code + PKCE flow with a loopback
/// redirect and vends a valid access token (refreshing when expired).
@MainActor
final class GoogleAuth: NSObject, ObservableObject {
    @Published private(set) var isConnected: Bool

    private static let tokensAccount = "google-tokens"
    private let tokenEndpoint = URL(string: "https://oauth2.googleapis.com/token")!

    override init() {
        isConnected = GoogleAuth.loadTokens() != nil
        super.init()
    }

    var isConfigured: Bool { !GoogleCredentials.clientID.isEmpty && !GoogleCredentials.clientSecret.isEmpty }

    func connect() async throws {
        guard isConfigured else { throw GoogleAuthError.notConfigured }
        let state = UUID().uuidString
        let verifier = Self.randomCodeVerifier()

        var components = URLComponents(string: "https://accounts.google.com/o/oauth2/v2/auth")!
        components.queryItems = [
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "client_id", value: GoogleCredentials.clientID),
            URLQueryItem(name: "redirect_uri", value: GoogleCredentials.redirectURI),
            URLQueryItem(name: "scope", value: GoogleCredentials.scope),
            URLQueryItem(name: "access_type", value: "offline"),
            URLQueryItem(name: "prompt", value: "consent"),
            URLQueryItem(name: "state", value: state),
            URLQueryItem(name: "code_challenge", value: Self.codeChallenge(for: verifier)),
            URLQueryItem(name: "code_challenge_method", value: "S256")
        ]

        let server = LoopbackOAuthServer(port: GoogleCredentials.redirectPort)
        async let redirect = server.waitForRedirect()
        openInBrowser(components.url!)
        let items = try await redirect

        if let error = items.first(where: { $0.name == "error" })?.value {
            throw GoogleAuthError.server(error)
        }
        guard items.first(where: { $0.name == "state" })?.value == state,
              let code = items.first(where: { $0.name == "code" })?.value else {
            throw GoogleAuthError.server(String(localized: "Invalid response from the sign-in."))
        }

        let tokens = try await requestTokens([
            "grant_type": "authorization_code",
            "client_id": GoogleCredentials.clientID,
            "client_secret": GoogleCredentials.clientSecret,
            "code": code,
            "code_verifier": verifier,
            "redirect_uri": GoogleCredentials.redirectURI
        ])
        GoogleAuth.saveTokens(tokens)
        isConnected = true
        NSApp.activate(ignoringOtherApps: true)
    }

    func disconnect() {
        KeychainStore.delete(account: GoogleAuth.tokensAccount)
        isConnected = false
    }

    /// A currently valid access token, refreshing if needed.
    func validAccessToken() async throws -> String {
        guard let tokens = GoogleAuth.loadTokens() else { throw GoogleAuthError.notConnected }
        if tokens.isValid { return tokens.accessToken }
        let refreshed = try await requestTokens([
            "grant_type": "refresh_token",
            "client_id": GoogleCredentials.clientID,
            "client_secret": GoogleCredentials.clientSecret,
            "refresh_token": tokens.refreshToken
        ])
        GoogleAuth.saveTokens(refreshed)
        return refreshed.accessToken
    }

    private func openInBrowser(_ url: URL) {
        guard let appURL = MiroBrowser.selectedApplicationURL else {
            NSWorkspace.shared.open(url)
            return
        }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        NSWorkspace.shared.open([url], withApplicationAt: appURL, configuration: configuration)
    }

    // MARK: - Token endpoint

    private func requestTokens(_ params: [String: String]) async throws -> GoogleTokens {
        var request = URLRequest(url: tokenEndpoint)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        var body = URLComponents()
        body.queryItems = params.map { URLQueryItem(name: $0.key, value: $0.value) }
        request.httpBody = body.percentEncodedQuery?.data(using: .utf8)

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw GoogleAuthError.server(String(data: data, encoding: .utf8) ?? String(localized: "Token request failed."))
        }
        struct TokenResponse: Decodable {
            let access_token: String
            let refresh_token: String?
            let expires_in: Double
        }
        let decoded = try JSONDecoder().decode(TokenResponse.self, from: data)
        // Google omits refresh_token on refresh; keep the previously stored one.
        let refresh = decoded.refresh_token ?? GoogleAuth.loadTokens()?.refreshToken ?? ""
        return GoogleTokens(
            accessToken: decoded.access_token,
            refreshToken: refresh,
            expiresAt: Date().addingTimeInterval(decoded.expires_in)
        )
    }

    // MARK: - PKCE

    private static func randomCodeVerifier() -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        return base64URL(Data(bytes))
    }

    private static func codeChallenge(for verifier: String) -> String {
        base64URL(Data(SHA256.hash(data: Data(verifier.utf8))))
    }

    private static func base64URL(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    // MARK: - Token persistence (Keychain)

    private static func loadTokens() -> GoogleTokens? {
        guard let string = KeychainStore.get(account: tokensAccount),
              let data = string.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(GoogleTokens.self, from: data)
    }

    private static func saveTokens(_ tokens: GoogleTokens) {
        guard let data = try? JSONEncoder().encode(tokens),
              let string = String(data: data, encoding: .utf8) else { return }
        KeychainStore.set(string, account: tokensAccount)
    }
}
