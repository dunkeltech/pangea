// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Jan Gehring
//
// This file is part of Pangea. See the LICENSE file for details.

import AppKit

/// Helpers for turning `NSImage`/pasteboard content into the compact PNG bytes a
/// whiteboard image node stores, and for decoding them back for display.
enum WhiteboardImage {
    /// Downscales `image` so its largest side is at most `maxPixels`, then returns
    /// PNG bytes plus the resulting pixel size (used to seed the node's frame).
    static func normalized(_ image: NSImage, maxPixels: CGFloat = 1000) -> (data: Data, size: CGSize)? {
        guard let tiff = image.tiffRepresentation, let source = NSBitmapImageRep(data: tiff) else { return nil }
        let pixelW = CGFloat(source.pixelsWide), pixelH = CGFloat(source.pixelsHigh)
        guard pixelW > 0, pixelH > 0 else { return nil }

        let scale = min(1, maxPixels / max(pixelW, pixelH))
        let targetW = max(1, Int((pixelW * scale).rounded()))
        let targetH = max(1, Int((pixelH * scale).rounded()))

        guard let target = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: targetW, pixelsHigh: targetH,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ) else { return nil }
        target.size = NSSize(width: targetW, height: targetH)

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: target)
        image.draw(in: NSRect(x: 0, y: 0, width: targetW, height: targetH),
                   from: .zero, operation: .copy, fraction: 1)
        NSGraphicsContext.restoreGraphicsState()

        guard let png = target.representation(using: .png, properties: [:]) else { return nil }
        return (png, CGSize(width: targetW, height: targetH))
    }

    /// Whether the pasteboard currently holds an image (or an image file URL).
    static func pasteboardHasImage(_ pasteboard: NSPasteboard) -> Bool {
        pasteboard.canReadObject(forClasses: [NSImage.self], options: nil)
    }

    /// Reads the first image from the pasteboard (raw image data or a file URL)
    /// and normalizes it for storage.
    static func fromPasteboard(_ pasteboard: NSPasteboard) -> (data: Data, size: CGSize)? {
        guard let images = pasteboard.readObjects(forClasses: [NSImage.self], options: nil) as? [NSImage],
              let image = images.first else { return nil }
        return normalized(image)
    }
}

/// Caches decoded `NSImage`s so a whiteboard doesn't re-decode PNG bytes on every
/// SwiftUI layout pass. Keyed by node id + byte count so edits invalidate.
enum DiagramImageCache {
    // NSCache is internally thread-safe; the compiler just can't prove it.
    nonisolated(unsafe) private static let cache = NSCache<NSString, NSImage>()

    static func image(id: UUID, data: Data) -> NSImage? {
        let key = "\(id.uuidString)-\(data.count)" as NSString
        if let cached = cache.object(forKey: key) { return cached }
        guard let image = NSImage(data: data) else { return nil }
        cache.setObject(image, forKey: key)
        return image
    }
}
