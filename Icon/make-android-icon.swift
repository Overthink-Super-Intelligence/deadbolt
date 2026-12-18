// Draws Deadbolt's Android adaptive-icon layers (same padlock-with-dial as the Mac icon).
// Usage: swift Icon/make-android-icon.swift <android/app/src/main/res>
// Writes mipmap-*/ic_launcher_foreground.png and ic_launcher_background.png at every density.
import AppKit
import CoreGraphics

let resDir = CommandLine.arguments.dropFirst().first ?? "android/app/src/main/res"

func rgb(_ hex: UInt32, _ a: CGFloat = 1) -> CGColor {
    CGColor(red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: a)
}
let paper = rgb(0xEFE5CF)
let ink = rgb(0x1E1C1A)
let red = rgb(0xE5432A)

func context(_ size: Int) -> CGContext {
    let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.translateBy(x: 0, y: CGFloat(size))
    ctx.scaleBy(x: 1, y: -1)
    return ctx
}

func save(_ ctx: CGContext, _ path: String) {
    let rep = NSBitmapImageRep(cgImage: ctx.makeImage()!)
    try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: path))
}

/// The lock, in icon units (dial radius 250, whole lock 500 × 695), scaled by `u`, top-left at `origin`.
func drawLock(_ ctx: CGContext, origin: CGPoint, u: CGFloat) {
    let c = CGPoint(x: origin.x + 250 * u, y: origin.y + 445 * u)
    func pt(_ a: CGFloat, _ r: CGFloat, _ o: CGPoint? = nil) -> CGPoint {
        let p = o ?? c
        return CGPoint(x: p.x + cos(a) * r * u, y: p.y + sin(a) * r * u)
    }
    func circle(_ r: CGFloat) -> CGRect { CGRect(x: c.x - r * u, y: c.y - r * u, width: 2 * r * u, height: 2 * r * u) }

    let arcC = CGPoint(x: c.x, y: c.y - 296 * u)
    let shackle = CGMutablePath()
    shackle.move(to: CGPoint(x: c.x - 116 * u, y: c.y - 120 * u))
    shackle.addLine(to: CGPoint(x: c.x - 116 * u, y: arcC.y))
    shackle.addArc(center: arcC, radius: 116 * u, startAngle: .pi, endAngle: 0, clockwise: false)
    shackle.addLine(to: CGPoint(x: c.x + 116 * u, y: c.y - 120 * u))
    ctx.setStrokeColor(ink); ctx.setLineWidth(66 * u); ctx.setLineCap(.butt)
    ctx.addPath(shackle); ctx.strokePath()

    ctx.setFillColor(ink); ctx.fillEllipse(in: circle(250))
    ctx.setFillColor(paper); ctx.fillEllipse(in: circle(202))

    let start = -CGFloat.pi / 2, sweep = CGFloat.pi * 2 * 0.70
    let off = CGPoint(x: c.x + 5 * u, y: c.y + 4 * u)
    let wedge = CGMutablePath()
    wedge.move(to: off)
    for i in 0...120 { wedge.addLine(to: pt(start - sweep * CGFloat(i) / 120, 168, off)) }
    wedge.closeSubpath()
    ctx.setFillColor(red); ctx.addPath(wedge); ctx.fillPath()

    ctx.setStrokeColor(ink); ctx.setLineCap(.butt)
    for i in 0..<60 {
        let a = CGFloat(i) / 60 * .pi * 2 - .pi / 2
        let major = i % 5 == 0
        ctx.setLineWidth((major ? 13 : 5) * u)
        ctx.move(to: pt(a, major ? 172 : 184)); ctx.addLine(to: pt(a, 193)); ctx.strokePath()
    }
    ctx.setLineWidth(18 * u); ctx.setLineCap(.round)
    ctx.move(to: c); ctx.addLine(to: pt(start - sweep, 142)); ctx.strokePath()
    ctx.setFillColor(ink); ctx.fillEllipse(in: circle(30))
    ctx.setFillColor(paper); ctx.fillEllipse(in: circle(10))
}

// Adaptive icons are 108dp; only the middle ~66dp circle is guaranteed to show.
for (name, px) in [("mdpi", 108), ("hdpi", 162), ("xhdpi", 216), ("xxhdpi", 324), ("xxxhdpi", 432)] {
    let dir = "\(resDir)/mipmap-\(name)"
    try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
    let s = CGFloat(px)

    let fg = context(px)
    let lockH = s * 0.56
    let u = lockH / 695
    drawLock(fg, origin: CGPoint(x: (s - 500 * u) / 2, y: (s - lockH) / 2 + s * 0.01), u: u)
    save(fg, "\(dir)/ic_launcher_foreground.png")

    let bg = context(px)
    bg.setFillColor(paper); bg.fill(CGRect(x: 0, y: 0, width: s, height: s))
    var seed: UInt64 = 0x4D6163426C6F636B
    func rand() -> CGFloat {
        seed = seed &* 6364136223846793005 &+ 1442695040888963407
        return CGFloat(seed >> 33) / CGFloat(1 << 31)
    }
    for _ in 0..<Int(s * s / 40) {
        let d = (1 + rand() * 2.2) * s / 1024 * 2.4
        bg.setFillColor(rand() < 0.5 ? rgb(0x000000, 0.05) : rgb(0xFFFFFF, 0.07))
        bg.fill(CGRect(x: rand() * s, y: rand() * s, width: d, height: d))
    }
    save(bg, "\(dir)/ic_launcher_background.png")
}
print("wrote Android icon layers to \(resDir)")
