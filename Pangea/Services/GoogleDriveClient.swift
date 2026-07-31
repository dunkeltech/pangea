// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Jan Gehring
//
// This file is part of Pangea. See the LICENSE file for details.

import Foundation
import Observation

/// A Google Docs editor kind, derived from the URL.
enum GoogleDocKind: String, Sendable {
    case document
    case spreadsheet
    case presentation

    /// Export MIME type for plain-text extraction (RAG).
    var exportMime: String {
        switch self {
        case .spreadsheet: return "text/csv"
        default: return "text/plain"
        }
    }

    var label: String {
        switch self {
        case .document: return "Google Doc"
        case .spreadsheet: return "Google Sheet"
        case .presentation: return "Google Slides"
        }
    }
}

/// A reference to a Google Docs/Sheets/Slides file parsed from its URL.
struct GoogleDocRef: Equatable, Sendable {
    let id: String
    let kind: GoogleDocKind

    /// Parses `https://docs.google.com/{document|spreadsheets|presentation}/d/{ID}/…`.
    static func parse(_ input: String) -> GoogleDocRef? {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let components = URLComponents(string: trimmed),
              components.host?.contains("google.com") == true else { return nil }
        let parts = components.path.split(separator: "/").map(String.init)
        guard let dIndex = parts.firstIndex(of: "d"), dIndex + 1 < parts.count else { return nil }
        let id = parts[dIndex + 1]
        guard !id.isEmpty else { return nil }
        let kind: GoogleDocKind
        switch parts.first {
        case "document": kind = .document
        case "spreadsheets": kind = .spreadsheet
        case "presentation": kind = .presentation
        default: return nil
        }
        return GoogleDocRef(id: id, kind: kind)
    }

    /// The read-only preview URL to render in a WebView.
    var previewURL: URL? {
        let segment: String
        switch kind {
        case .document: segment = "document"
        case .spreadsheet: segment = "spreadsheets"
        case .presentation: segment = "presentation"
        }
        return URL(string: "https://docs.google.com/\(segment)/d/\(id)/preview")
    }
}

enum GoogleDriveError: LocalizedError {
    case invalidURL
    case api(status: Int, message: String)

    var errorDescription: String? {
        switch self {
        case .invalidURL: return String(localized: "Not a valid Google Docs URL.")
        case let .api(status, message): return String(localized: "Google Drive request failed (HTTP \(status)): \(message)")
        }
    }
}

/// Reads Google Docs/Sheets metadata and exported text via the Drive REST API.
/// Stateless and `Sendable`; the access token is fetched lazily per request.
struct GoogleDriveClient {
    private let token: @Sendable () async throws -> String
    private let session: URLSession
    private let base = URL(string: "https://www.googleapis.com/drive/v3")!
    private let maxChars = 50_000

    init(token: @escaping @Sendable () async throws -> String, session: URLSession = .shared) {
        self.token = token
        self.session = session
    }

    /// File title + fetched (capped) plain text for a parsed reference.
    func fetch(_ ref: GoogleDocRef) async throws -> (title: String, text: String) {
        async let title = metadataName(id: ref.id)
        async let body = exportText(id: ref.id, kind: ref.kind)
        return (try await title, try await body)
    }

    private func metadataName(id: String) async throws -> String {
        var components = URLComponents(url: base.appendingPathComponent("files/\(id)"), resolvingAgainstBaseURL: false)!
        components.queryItems = [URLQueryItem(name: "fields", value: "name,mimeType")]
        let data = try await get(components.url!)
        struct Meta: Decodable { let name: String? }
        let name = (try? JSONDecoder().decode(Meta.self, from: data))?.name
        return (name?.isEmpty == false ? name! : String(localized: "Google document"))
    }

    private func exportText(id: String, kind: GoogleDocKind) async throws -> String {
        var components = URLComponents(url: base.appendingPathComponent("files/\(id)/export"), resolvingAgainstBaseURL: false)!
        components.queryItems = [URLQueryItem(name: "mimeType", value: kind.exportMime)]
        let data = try await get(components.url!)
        return String((String(data: data, encoding: .utf8) ?? "").prefix(maxChars))
    }

    private func get(_ url: URL) async throws -> Data {
        var request = URLRequest(url: url)
        request.setValue("Bearer \(try await token())", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw GoogleDriveError.api(status: -1, message: String(localized: "No HTTP response"))
        }
        guard (200..<300).contains(http.statusCode) else {
            throw GoogleDriveError.api(status: http.statusCode, message: String(data: data, encoding: .utf8) ?? String(localized: "Error"))
        }
        return data
    }
}

/// Bridges the UI to Google Drive, building the token provider from the shared
/// `GoogleAuth`. `@MainActor @Observable` so it can be injected into the SwiftUI
/// environment like `MiroExportService`.
@MainActor
@Observable
final class GoogleDocService {
    private let auth: GoogleAuth

    init(auth: GoogleAuth) { self.auth = auth }

    var isConnected: Bool { auth.isConnected }

    /// Fetches a doc's title + text, or nil if the URL isn't a Google Doc.
    func fetch(_ url: String) async throws -> (title: String, text: String)? {
        guard let ref = GoogleDocRef.parse(url) else { throw GoogleDriveError.invalidURL }
        let client = GoogleDriveClient(token: { [auth] in try await auth.validAccessToken() })
        return try await client.fetch(ref)
    }
}
