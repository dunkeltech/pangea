// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Jan Gehring
//
// This file is part of Pangea. See the LICENSE file for details.

import CoreGraphics
import Foundation

/// Pure geometry for the whiteboard: where connectors meet node borders,
/// hit-testing edges, and arrowhead points. Kept free of SwiftUI so it can be
/// unit-tested directly.
enum DiagramGeometry {
    /// The point on a node's border along the ray from its centre towards `target`.
    /// Rectangles/text boxes clip to the rectangle edge; ellipses to the ellipse.
    static func borderPoint(of rect: CGRect, shape: NodeShape, towards target: CGPoint) -> CGPoint {
        let c = CGPoint(x: rect.midX, y: rect.midY)
        let dx = target.x - c.x
        let dy = target.y - c.y
        guard dx != 0 || dy != 0 else { return c }

        let halfW = rect.width / 2
        let halfH = rect.height / 2
        guard halfW > 0, halfH > 0 else { return c }

        switch shape {
        case .ellipse:
            let denom = (dx * dx) / (halfW * halfW) + (dy * dy) / (halfH * halfH)
            guard denom > 0 else { return c }
            let t = 1 / denom.squareRoot()
            return CGPoint(x: c.x + dx * t, y: c.y + dy * t)
        case .rectangle, .stickyNote, .text, .frame:
            let scaleX = dx == 0 ? CGFloat.greatestFiniteMagnitude : halfW / abs(dx)
            let scaleY = dy == 0 ? CGFloat.greatestFiniteMagnitude : halfH / abs(dy)
            let t = min(scaleX, scaleY)
            return CGPoint(x: c.x + dx * t, y: c.y + dy * t)
        }
    }

    /// Shortest distance from `p` to the segment `a`–`b` (used to click an edge).
    static func distance(from p: CGPoint, toSegment a: CGPoint, _ b: CGPoint) -> CGFloat {
        let abx = b.x - a.x
        let aby = b.y - a.y
        let lengthSquared = abx * abx + aby * aby
        guard lengthSquared > 0 else { return hypot(p.x - a.x, p.y - a.y) }
        var t = ((p.x - a.x) * abx + (p.y - a.y) * aby) / lengthSquared
        t = max(0, min(1, t))
        let proj = CGPoint(x: a.x + abx * t, y: a.y + aby * t)
        return hypot(p.x - proj.x, p.y - proj.y)
    }

    /// A point on the quadratic Bézier a→control→b at parameter `t` (0…1).
    static func quadraticPoint(_ a: CGPoint, _ control: CGPoint, _ b: CGPoint, t: CGFloat) -> CGPoint {
        let mt = 1 - t
        return CGPoint(
            x: mt * mt * a.x + 2 * mt * t * control.x + t * t * b.x,
            y: mt * mt * a.y + 2 * mt * t * control.y + t * t * b.y
        )
    }

    /// Approximate shortest distance from `p` to the quadratic curve, by sampling.
    static func distanceToQuadratic(from p: CGPoint, a: CGPoint, control: CGPoint, b: CGPoint, samples: Int = 18) -> CGFloat {
        var prev = a
        var best = CGFloat.greatestFiniteMagnitude
        for i in 1...max(1, samples) {
            let t = CGFloat(i) / CGFloat(samples)
            let cur = quadraticPoint(a, control, b, t: t)
            best = min(best, distance(from: p, toSegment: prev, cur))
            prev = cur
        }
        return best
    }

    /// The two barb points of an arrowhead whose tip is at `tip`, pointing away
    /// from `source`.
    static func arrowHead(at tip: CGPoint, from source: CGPoint, size: CGFloat) -> [CGPoint] {
        let dx = tip.x - source.x
        let dy = tip.y - source.y
        let length = hypot(dx, dy)
        guard length > 0 else { return [tip, tip] }
        let ux = -dx / length // pointing back towards the source
        let uy = -dy / length
        let angle = CGFloat.pi / 7 // ~25°

        func rotated(_ x: CGFloat, _ y: CGFloat, by a: CGFloat) -> (CGFloat, CGFloat) {
            (x * cos(a) - y * sin(a), x * sin(a) + y * cos(a))
        }
        let (lx, ly) = rotated(ux, uy, by: angle)
        let (rx, ry) = rotated(ux, uy, by: -angle)
        return [
            CGPoint(x: tip.x + lx * size, y: tip.y + ly * size),
            CGPoint(x: tip.x + rx * size, y: tip.y + ry * size),
        ]
    }
}
