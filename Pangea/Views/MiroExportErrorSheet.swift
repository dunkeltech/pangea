// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Jan Gehring
//
// This file is part of Pangea. See the LICENSE file for details.

import SwiftUI
import WebKit
import AppKit

/// State required to display an export failure sheet and optionally resume
/// from a saved checkpoint.
struct MiroExportErrorState: Identifiable {
    let id = UUID()
    let message: String
    let htmlBody: String?
    let diagram: Diagram
    let scope: MiroExportScope
    let boardRef: String
    let checkpoint: MiroExportCheckpoint?
}

/// Scrollable, selectable error sheet for Miro export failures. When the server
/// returned an HTML page, lets the user switch between extracted plain text and
/// a sandboxed HTML preview, copy the details, or resume from the checkpoint.
struct MiroExportErrorSheet: View {
    private enum DisplayMode: Hashable { case text, html }

    let state: MiroExportErrorState
    var onDismiss: () -> Void
    var onResume: (MiroExportCheckpoint) -> Void

    @State private var displayMode: DisplayMode = .text
    @State private var copied = false

    private var resumableCheckpoint: MiroExportCheckpoint? {
        guard let checkpoint = state.checkpoint,
              checkpoint.matches(diagram: state.diagram, scope: state.scope) else {
            return nil
        }
        return checkpoint
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.title2)
                    .foregroundStyle(.red)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Export failed")
                        .font(.headline)
                    if let cp = resumableCheckpoint {
                        let doneNodes = cp.exportedNodeCount(in: state.diagram)
                        let doneEdges = cp.exportedEdgeCount(in: state.diagram)
                        Text("\(doneNodes) of \(state.diagram.nodes.count) element(s) and \(doneEdges) of \(state.diagram.edges.count) connection(s) were already created in Miro.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 0)
            }

            if state.htmlBody != nil {
                Picker("View", selection: $displayMode) {
                    Text("Text").tag(DisplayMode.text)
                    Text("HTML").tag(DisplayMode.html)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }

            Group {
                if displayMode == .html, let html = state.htmlBody {
                    MiroErrorHTMLWebView(html: html)
                } else {
                    ScrollView {
                        Text(state.message)
                            .font(.body)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(10)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(nsColor: .textBackgroundColor))
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .overlay(
                RoundedRectangle(cornerRadius: 6)
                    .stroke(Color.secondary.opacity(0.25), lineWidth: 1)
            )

            HStack {
                Button(copied ? String(localized: "Copied") : String(localized: "Copy")) {
                    copyToPasteboard()
                }
                Spacer()
                Button("Close", role: .cancel, action: onDismiss)
                    .keyboardShortcut(.cancelAction)
                if let cp = resumableCheckpoint {
                    Button("Resume") { onResume(cp) }
                        .keyboardShortcut(.defaultAction)
                }
            }
        }
        .padding(20)
        .frame(width: 560, height: 420)
    }

    private func copyToPasteboard() {
        let content: String
        if displayMode == .html, let html = state.htmlBody {
            content = html
        } else {
            content = state.message
        }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(content, forType: .string)
        copied = true
    }
}

/// Renders an HTML error body without executing scripts or following external links.
private struct MiroErrorHTMLWebView: NSViewRepresentable {
    let html: String

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = context.coordinator
        context.coordinator.loadedHTML = html
        webView.loadHTMLString(html, baseURL: nil)
        return webView
    }

    func updateNSView(_ webView: WKWebView, context: Context) {
        if context.coordinator.loadedHTML != html {
            context.coordinator.loadedHTML = html
            webView.loadHTMLString(html, baseURL: nil)
        }
    }

    final class Coordinator: NSObject, WKNavigationDelegate {
        var loadedHTML: String?

        func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationAction: WKNavigationAction,
            decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy) -> Void
        ) {
            // Allow the initial loadHTMLString load, block clicked links.
            if navigationAction.navigationType == .other {
                decisionHandler(.allow)
            } else {
                decisionHandler(.cancel)
            }
        }
    }
}
