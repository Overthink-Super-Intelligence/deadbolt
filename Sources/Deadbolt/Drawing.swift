// Extracted drawing components shared by every page.
import AppKit
import SwiftUI

// MARK: - The padlock dial (same drawing as the app icon, in dark inks)

struct LockDial: View, Animatable {
    /// Share of the block still to go, 0...1.
    var fraction: Double
    var animatableData: Double {
        get { fraction }
        set { fraction = newValue }
    }

    var body: some View {
        Canvas { ctx, size in
            // Geometry in icon units: dial radius 250, total 500 × 695.
            let u = min(size.width / 500, size.height / 695)
            let c = CGPoint(x: size.width / 2, y: (size.height - 695 * u) / 2 + 445 * u)
            func pt(_ a: Double, _ r: Double, around p: CGPoint? = nil) -> CGPoint {
                let o = p ?? c
                return CGPoint(x: o.x + cos(a) * r * u, y: o.y + sin(a) * r * u)
            }
            func circle(_ r: Double) -> Path {
                Path(ellipseIn: CGRect(x: c.x - r * u, y: c.y - r * u, width: 2 * r * u, height: 2 * r * u))
            }

            // Shackle
            var shackle = Path()
            let arcC = CGPoint(x: c.x, y: c.y - 296 * u)
            shackle.move(to: CGPoint(x: c.x - 116 * u, y: c.y - 120 * u))
            shackle.addLine(to: CGPoint(x: c.x - 116 * u, y: arcC.y))
            shackle.addArc(center: arcC, radius: 116 * u, startAngle: .degrees(180), endAngle: .degrees(0), clockwise: false)
            shackle.addLine(to: CGPoint(x: c.x + 116 * u, y: c.y - 120 * u))
            ctx.stroke(shackle, with: .color(Ink.cream), style: StrokeStyle(lineWidth: 66 * u))

            // Body + face
            ctx.fill(circle(250), with: .color(Ink.cream))
            ctx.fill(circle(202), with: .color(Ink.face))

            // Time left: red wedge from 12 o'clock, running anticlockwise, slightly off-register.
            let f = max(0, min(1, fraction))
            let start = -Double.pi / 2
            let sweep = 2 * Double.pi * f
            if f > 0.001 {
                let off = CGPoint(x: c.x + 5 * u, y: c.y + 4 * u)
                var wedge = Path()
                wedge.move(to: off)
                let steps = max(2, Int(120 * f))
                for i in 0...steps {
                    wedge.addLine(to: pt(start - sweep * Double(i) / Double(steps), 168, around: off))
                }
                wedge.closeSubpath()
                ctx.fill(wedge, with: .color(Ink.red))
            }

            // Ticks
            for i in 0..<60 {
                let a = Double(i) / 60 * 2 * .pi - .pi / 2
                let major = i % 5 == 0
                var t = Path()
                t.move(to: pt(a, major ? 172 : 184))
                t.addLine(to: pt(a, 193))
                ctx.stroke(t, with: .color(Ink.cream), lineWidth: (major ? 13 : 5) * u)
            }

            // Hand + hub
            var hand = Path()
            hand.move(to: c)
            hand.addLine(to: pt(start - sweep, 142))
            ctx.stroke(hand, with: .color(Ink.cream), style: StrokeStyle(lineWidth: 18 * u, lineCap: .round))
            ctx.fill(circle(30), with: .color(Ink.cream))
            ctx.fill(circle(10), with: .color(Ink.face))
        }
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

/// The padlock-with-a-timer in characters. The red part is the time left.
struct AsciiLock: View {
    var size: CGFloat = 7.5
    var body: some View {
        let c = Ink.cream, r = Ink.red
        let lines: [[(String, Color)]] = [
            [("  .--.  ", c)],
            [("  |  |  ", c)],
            [(".-'--'-.", c)],
            [("|", c), ("##", r), ("o-  ", c), ("|", c)],
            [("|", c), ("##", r), ("    ", c), ("|", c)],
            [("'-....-'", c)],
        ]
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(lines.enumerated()), id: \.offset) { _, parts in
                parts.reduce(Text("")) { $0 + Text($1.0).foregroundColor($1.1) }
            }
        }
        .font(.system(size: size, weight: .bold, design: .monospaced))
        .fixedSize()
        .accessibilityLabel("Deadbolt")
    }
}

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
