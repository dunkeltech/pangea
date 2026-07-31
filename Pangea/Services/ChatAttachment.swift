// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Jan Gehring
//
// This file is part of Pangea. See the LICENSE file for details.

import AppKit
import UniformTypeIdentifiers

/// An image or PDF attached to a research message, sent to the model as a
/// multimodal content part.
struct ChatAttachment: Identifiable, Equatable {
    enum Kind: Equatable { case image, pdf }

    let id = UUID()
    let kind: Kind
    let filename: String
    let mimeType: String
    let data: Data

    var dataURL: String { "data:\(mimeType);base64,\(data.base64EncodedString())" }

    /// OpenAI/OpenRouter content part representation.
    func contentPart() -> [String: Any] {
        switch kind {
        case .image:
            return ["type": "image_url", "image_url": ["url": dataURL]]
        case .pdf:
            return ["type": "file", "file": ["filename": filename, "file_data": dataURL]]
        }
    }

    static func == (lhs: ChatAttachment, rhs: ChatAttachment) -> Bool { lhs.id == rhs.id }

    // MARK: - Loading

    /// Max attachment size (base64 inflates ~33%, keep requests sane).
    static let maxBytes = 20 * 1024 * 1024

    static func load(url: URL) -> ChatAttachment? {
        let needsAccess = url.startAccessingSecurityScopedResource()
        defer { if needsAccess { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url), data.count <= maxBytes else { return nil }
        let ext = url.pathExtension.lowercased()
        let type = UTType(filenameExtension: ext)

        if ext == "pdf" || type?.conforms(to: .pdf) == true {
            guard data.count <= maxBytes else { return nil }
            return ChatAttachment(kind: .pdf, filename: url.lastPathComponent, mimeType: "application/pdf", data: data)
        }
        if type?.conforms(to: .image) == true || ["png", "jpg", "jpeg", "gif", "webp", "heic", "tiff", "bmp"].contains(ext) {
            return normalizedImage(data: data, filename: url.lastPathComponent, mimeType: type?.preferredMIMEType)
        }
        return nil
    }

    /// Normalises image data. Uncompressed formats (e.g. clipboard TIFF from a
    /// retina screenshot) are converted to PNG *before* the size check, so a
    /// large raw TIFF isn't rejected when its PNG would be small.
    static func normalizedImage(data: Data, filename: String, mimeType: String?) -> ChatAttachment? {
        // Already compressed → use directly if within limit.
        if let mimeType, mimeType == "image/png" || mimeType == "image/jpeg", data.count <= maxBytes {
            return ChatAttachment(kind: .image, filename: filename, mimeType: mimeType, data: data)
        }
        // Convert anything else (TIFF/HEIC/…) to PNG, then check the PNG size.
        if let rep = NSBitmapImageRep(data: data), let png = rep.representation(using: .png, properties: [:]) {
            guard png.count <= maxBytes else { return nil }
            let name = (filename as NSString).deletingPathExtension + ".png"
            return ChatAttachment(kind: .image, filename: name.isEmpty ? "bild.png" : name, mimeType: "image/png", data: png)
        }
        // Fallback: raw data if small enough.
        if let mimeType, data.count <= maxBytes {
            return ChatAttachment(kind: .image, filename: filename, mimeType: mimeType, data: data)
        }
        return nil
    }
}

/// Builds message content: a plain string, or a parts array when there are
/// attachments.
enum ChatContent {
    static func userContent(text: String, attachments: [ChatAttachment]) -> Any {
        guard !attachments.isEmpty else { return text }
        var parts: [[String: Any]] = []
        if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            parts.append(["type": "text", "text": text])
        }
        parts.append(contentsOf: attachments.map { $0.contentPart() })
        return parts
    }
}

/// Loads attachments from pasteboard / drag providers.
enum AttachmentLoader {
    @MainActor
    static func load(from providers: [NSItemProvider]) async -> [ChatAttachment] {
        var result: [ChatAttachment] = []
        for provider in providers {
            if let attachment = await load(provider) { result.append(attachment) }
        }
        return result
    }

    @MainActor
    static func loadFromPasteboard() -> [ChatAttachment] {
        let pasteboard = NSPasteboard.general

        // 1) Copied files (images/PDFs).
        if let urls = pasteboard.readObjects(forClasses: [NSURL.self]) as? [URL] {
            let loaded = urls.filter(\.isFileURL).compactMap { ChatAttachment.load(url: $0) }
            if !loaded.isEmpty { return loaded }
        }
        // 2) Raw PDF data.
        if let pdf = pasteboard.data(forType: .pdf) {
            return [ChatAttachment(kind: .pdf, filename: "pasted.pdf", mimeType: "application/pdf", data: pdf)]
        }
        // 3) Direct image data by common type.
        let imageTypes: [(NSPasteboard.PasteboardType, String)] = [
            (.png, "image/png"),
            (NSPasteboard.PasteboardType("public.jpeg"), "image/jpeg"),
            (.tiff, "image/tiff")
        ]
        for (type, mime) in imageTypes {
            if let data = pasteboard.data(forType: type),
               let attachment = ChatAttachment.normalizedImage(data: data, filename: "pasted.png", mimeType: mime) {
                return [attachment]
            }
        }
        // 4) NSImage convenience (covers remaining image formats).
        if let image = NSImage(pasteboard: pasteboard), let tiff = image.tiffRepresentation,
           let attachment = ChatAttachment.normalizedImage(data: tiff, filename: "pasted.png", mimeType: "image/tiff") {
            return [attachment]
        }
        return []
    }

    @MainActor
    private static func load(_ provider: NSItemProvider) async -> ChatAttachment? {
        if let url = await loadFileURL(provider) { return ChatAttachment.load(url: url) }
        if provider.hasItemConformingToTypeIdentifier(UTType.pdf.identifier),
           let data = await loadData(provider, UTType.pdf.identifier) {
            return ChatAttachment(kind: .pdf, filename: "dokument.pdf", mimeType: "application/pdf", data: data)
        }
        for type in [UTType.png, .jpeg, .tiff, .gif, .heic, .image] {
            if provider.hasItemConformingToTypeIdentifier(type.identifier),
               let data = await loadData(provider, type.identifier) {
                return ChatAttachment.normalizedImage(data: data, filename: "bild.png", mimeType: type.preferredMIMEType)
            }
        }
        return nil
    }

    @MainActor
    private static func loadFileURL(_ provider: NSItemProvider) async -> URL? {
        guard provider.canLoadObject(ofClass: URL.self) else { return nil }
        return await withCheckedContinuation { continuation in
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                continuation.resume(returning: url?.isFileURL == true ? url : nil)
            }
        }
    }

    @MainActor
    private static func loadData(_ provider: NSItemProvider, _ typeIdentifier: String) async -> Data? {
        await withCheckedContinuation { continuation in
            provider.loadDataRepresentation(forTypeIdentifier: typeIdentifier) { data, _ in
                continuation.resume(returning: data)
            }
        }
    }
}
