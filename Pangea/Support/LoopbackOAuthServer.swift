// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Jan Gehring
//
// This file is part of Pangea. See the LICENSE file for details.

import Foundation
import Network

/// A one-shot loopback HTTP listener that captures an OAuth redirect
/// (`http://localhost:<port>/…?code=…`). Used for providers that only allow
/// http(s) redirect URIs (Miro, Google), so no custom URL scheme is needed.
/// Synchronises its completion internally, hence `@unchecked Sendable`.
final class LoopbackOAuthServer: @unchecked Sendable {
    private let port: UInt16
    private let queue = DispatchQueue(label: "tech.dunkel.pangea.oauth-loopback")
    private let lock = NSLock()
    private var listener: NWListener?
    private var continuation: CheckedContinuation<[URLQueryItem], Error>?

    init(port: UInt16) { self.port = port }

    /// Resolves with the query items of the first request the browser makes.
    func waitForRedirect() async throws -> [URLQueryItem] {
        try await withCheckedThrowingContinuation { continuation in
            lock.lock(); self.continuation = continuation; lock.unlock()
            do {
                let listener = try NWListener(using: .tcp, on: NWEndpoint.Port(rawValue: port)!)
                self.listener = listener
                listener.newConnectionHandler = { [weak self] connection in
                    guard let self else { return }
                    connection.start(queue: self.queue)
                    self.receive(on: connection)
                }
                listener.stateUpdateHandler = { [weak self] state in
                    if case .failed(let error) = state { self?.finish(.failure(error)) }
                }
                listener.start(queue: queue)
            } catch {
                finish(.failure(error))
            }
        }
    }

    private func receive(on connection: NWConnection) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 8192) { [weak self] data, _, _, error in
            guard let self else { return }
            if let data, let request = String(data: data, encoding: .utf8),
               let items = Self.queryItems(fromRequest: request) {
                Self.respond(on: connection)
                self.finish(.success(items))
            } else if let error {
                self.finish(.failure(error))
            } else {
                connection.cancel()
            }
        }
    }

    /// Parses the query items from the request line "GET /callback?… HTTP/1.1".
    private static func queryItems(fromRequest request: String) -> [URLQueryItem]? {
        guard let line = request.split(separator: "\r\n").first else { return nil }
        let fields = line.split(separator: " ")
        guard fields.count >= 2 else { return nil }
        let path = String(fields[1])
        return URLComponents(string: "http://localhost\(path)")?.queryItems
    }

    private static func respond(on connection: NWConnection) {
        let heading = String(localized: "Pangea is now connected.")
        let hint = String(localized: "You can close this window.")
        let html = """
        <!doctype html><html><head><meta charset="utf-8"><title>Pangea</title></head>
        <body style="font-family:-apple-system,system-ui;text-align:center;padding-top:80px;color:#333">
        <h2>\(heading)</h2>
        <p>\(hint)</p></body></html>
        """
        let body = Data(html.utf8)
        let header = "HTTP/1.1 200 OK\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n"
        var out = Data(header.utf8)
        out.append(body)
        connection.send(content: out, completion: .contentProcessed { _ in connection.cancel() })
    }

    private func finish(_ result: Result<[URLQueryItem], Error>) {
        lock.lock()
        let continuation = self.continuation
        self.continuation = nil
        lock.unlock()
        guard let continuation else { return }
        listener?.cancel()
        listener = nil
        continuation.resume(with: result)
    }
}
