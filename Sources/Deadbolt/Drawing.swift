// Extracted drawing components shared by every page.
import AppKit
import SwiftUI

// MARK: - The padlock dial, in ASCII (same art as the app icon, drawn live)

/// The icon's padlock-with-a-timer made of characters. The red wedge is the share of
/// the block still to go, so it shrinks as the block counts down. Geometry and
/// character choice match Icon/make-icon.swift (1024-unit canvas).
struct LockDial: View {
    /// Share of the block still to go, 0...1.
    var fraction: Double
    /// Characters across. Fewer for small sizes.
    var cols = 30

    private static let ramp = Array(" .:-=+*#%@")
    private enum Ink3 { case none, body, wedge, face }

    var body: some View {
        Canvas { ctx, size in
            // The lock's bounding box in icon units, fitted into the view.
            let box = CGRect(x: 240, y: 110, width: 544, height: 760)
            let scale = min(size.width / box.width, size.height / box.height)
            let w = box.width * scale, h = box.height * scale
            let origin = CGPoint(x: (size.width - w) / 2, y: (size.height - h) / 2)
            let cellW = w / CGFloat(cols), cellH = cellW * 1.62
            let rows = Int(h / cellH)
            let top = origin.y + (h - CGFloat(rows) * cellH) / 2
            let font = Font.system(size: cellW / 0.602, weight: .bold, design: .monospaced)
            var cache: [String: GraphicsContext.ResolvedText] = [:]
            func glyph(_ ch: Character, _ color: Color, _ key: String) -> GraphicsContext.ResolvedText {
                if let t = cache[key] { return t }
                let t = ctx.resolve(Text(String(ch)).font(font).foregroundColor(color))
                cache[key] = t
                return t
            }
            let f = max(0, min(1, fraction))
            for r in 0..<rows {
                for col in 0..<cols {
                    var body = 0, wedge = 0, face = 0
                    for sy in 0..<8 { for sx in 0..<6 {
                        let px = origin.x + (CGFloat(col) + (CGFloat(sx) + 0.5) / 6) * cellW
                        let py = top + (CGFloat(r) + (CGFloat(sy) + 0.5) / 8) * cellH
                        // Back to icon units.
                        let x = box.minX + (px - origin.x) / scale, y = box.minY + (py - origin.y) / scale
                        switch Self.classify(x, y, fraction: f) {
                        case .body: body += 1
                        case .wedge: wedge += 1
                        case .face: face += 1
                        case .none: break
                        }
                    } }
                    let b = Double(body) / 48, wd = Double(wedge) / 48, fc = Double(face) / 48
                    func pick(_ coverage: Double, from lo: Int) -> Character {
                        Self.ramp[min(Self.ramp.count - 1, lo + Int(coverage * Double(Self.ramp.count - lo)))]
                    }
                    let at = CGPoint(x: origin.x + (CGFloat(col) + 0.5) * cellW, y: top + (CGFloat(r) + 0.5) * cellH)
                    if b >= wd && b > 0.12 {
                        let ch = pick(b, from: 4)
                        ctx.draw(glyph(ch, Ink.cream, "b\(ch)"), at: at)
                    } else if wd > 0.12 {
                        let ch = pick(wd, from: 3)
                        ctx.draw(glyph(ch, Ink.red, "w\(ch)"), at: at)
                    } else if fc > 0.5 && (r + col) % 2 == 0 {
                        ctx.draw(glyph(".", Ink.cream.opacity(0.3), "f"), at: at)
                    }
                }
            }
        }
        .accessibilityLabel("Padlock timer, \(Int((fraction * 100).rounded())) percent left")
    }

    /// What's at (x, y) in the icon's 1024-unit canvas, y down.
    private static func classify(_ x: CGFloat, _ y: CGFloat, fraction: Double) -> Ink3 {
        let cx: CGFloat = 512, cy: CGFloat = 600
        let dx = x - cx, dy = y - cy
        let r = (dx * dx + dy * dy).squareRoot()
        // Shackle: a U of centre-line radius 150, 78 thick, legs down into the dial.
        let arcY: CGFloat = 310, shR: CGFloat = 150, half: CGFloat = 39
        if y <= arcY {
            let d = ((x - cx) * (x - cx) + (y - arcY) * (y - arcY)).squareRoot()
            if abs(d - shR) <= half { return .body }
        } else if y <= cy - 120, abs(abs(x - cx) - shR) <= half {
            return .body
        }
        guard r <= 262 else { return .none }
        if r > 200 || r <= 34 { return .body }
        // Hand: from the centre to the wedge's edge.
        let handA = 2 * Double.pi * (1 - fraction)      // clockwise from 12 o'clock
        let hx = CGFloat(sin(handA)), hy = CGFloat(-cos(handA))
        let along = dx * hx + dy * hy
        if along >= 0 && along <= 150 && abs(dx * hy - dy * hx) <= 15 { return .body }
        // Wedge: from 12 o'clock, anticlockwise, `fraction` of the way round.
        if r <= 168 && fraction > 0 {
            var a = Double(atan2(dx, -dy))                // clockwise from 12
            if a < 0 { a += 2 * .pi }
            let anticlockwise = a == 0 ? 0 : 2 * .pi - a
            if anticlockwise <= 2 * .pi * fraction { return .wedge }
        }
        return .face
    }
}

/// Static film grain, seeded so it doesn't shimmer between redraws.
struct Grain: View {
    var body: some View {
        Canvas { ctx, size in
            var seed: UInt64 = 0x4D6163426C6F636B
            func rand() -> Double {
                seed = seed &* 6364136223846793005 &+ 1442695040888963407
                return Double(seed >> 33) / Double(1 << 31)
            }
            let count = Int(size.width * size.height / 55)
            for _ in 0..<count {
                let s = 0.6 + rand() * 1.3
                let r = CGRect(x: rand() * size.width, y: rand() * size.height, width: s, height: s)
                ctx.fill(Path(r), with: .color(rand() < 0.55 ? Color.white.opacity(0.035) : Color.black.opacity(0.25)))
            }
        }
        .allowsHitTesting(false)
    }
}

struct FlowLayout: Layout {
    var spacing: CGFloat = 6
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        arrange(width: proposal.width ?? .infinity, subviews: subviews).size
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let result = arrange(width: bounds.width, subviews: subviews)
        for (i, p) in result.positions.enumerated() {
            subviews[i].place(at: CGPoint(x: bounds.minX + p.x, y: bounds.minY + p.y), proposal: .unspecified)
        }
    }
    private func arrange(width: CGFloat, subviews: Subviews) -> (size: CGSize, positions: [CGPoint]) {
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0, maxX: CGFloat = 0
        var positions: [CGPoint] = []
        for s in subviews {
            let size = s.sizeThatFits(.unspecified)
            if x > 0 && x + size.width > width { x = 0; y += rowHeight + spacing; rowHeight = 0 }
            positions.append(CGPoint(x: x, y: y))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
            maxX = max(maxX, x)
        }
        return (CGSize(width: maxX, height: y + rowHeight), positions)
    }
}

// MARK: - ASCII logo (matches the app icon)

/// "DEADBOLT" in monospace with a blinking red cursor.
struct AsciiWordmark: View {
    var size: CGFloat = 19
    @State private var on = true
    var body: some View {
        HStack(spacing: 1) {
            Text("DEADBOLT").font(.system(size: size, weight: .heavy, design: .monospaced))
            Rectangle().fill(Ink.red).frame(width: size * 0.5, height: size * 0.13)
                .offset(y: size * 0.36).opacity(on ? 1 : 0)
        }
        .onReceive(Timer.publish(every: 0.6, on: .main, in: .common).autoconnect()) { _ in on.toggle() }
        .accessibilityHidden(true)
    }
}
