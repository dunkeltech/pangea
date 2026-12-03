// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Jan Gehring
//
// This file is part of Pangea. See the LICENSE file for details.

import AppKit
import CoreGraphics

/// Computes an appropriate font size for a sticky note so text scales
/// proportionally with the note's dimensions and shrinks automatically to
/// avoid overflowing when the note contains lots of text.
enum StickyNoteTextSizing {
    static let referenceSide: CGFloat = 160
    static let minFontSize: CGFloat = 6
    static let maxFontSize: CGFloat = 240
    static let horizontalPadding: CGFloat = 30
    static let verticalPadding: CGFloat = 24
    static let targetSideFraction: CGFloat = 0.42

    static func fontSize(
        for text: String,
        in nodeSize: CGSize,
        baseFontSize: CGFloat
    ) -> CGFloat {
        let minSide = max(1, min(nodeSize.width, nodeSize.height))
        let scale = minSide / referenceSide
        let targetSize = clamp(max(baseFontSize * scale, minSide * targetSideFraction))

        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return targetSize }

        let availableSize = CGSize(
            width: max(16, nodeSize.width - horizontalPadding),
            height: max(16, nodeSize.height - verticalPadding)
        )

        if fits(text, fontSize: targetSize, in: availableSize) {
            return targetSize
        }

        // Binary search the largest font size (0.5 pt precision) that fits.
        var low = minFontSize
        var high = targetSize
        for _ in 0..<12 {
            let mid = (low + high) / 2
            if fits(text, fontSize: mid, in: availableSize) {
                low = mid
            } else {
                high = mid
            }
        }
        return clamp((low * 2).rounded(.down) / 2)
    }

    private static func fits(_ text: String, fontSize: CGFloat, in bounds: CGSize) -> Bool {
        let font = NSFont.systemFont(ofSize: fontSize)
        let storage = NSTextStorage(
            string: text,
            attributes: [.font: font]
        )
        let container = NSTextContainer(size: CGSize(width: bounds.width, height: .greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        let manager = NSLayoutManager()
        manager.addTextContainer(container)
        storage.addLayoutManager(manager)
        manager.ensureLayout(for: container)

        let used = manager.usedRect(for: container)
        return used.height <= bounds.height + 0.5 && used.width <= bounds.width + 0.5
    }

    private static func clamp(_ value: CGFloat) -> CGFloat {
        min(maxFontSize, max(minFontSize, value))
    }
}
