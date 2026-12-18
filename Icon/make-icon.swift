// Draws the Deadbolt icon in ASCII: the padlock-with-a-timer-dial, rebuilt from
// monospace characters on a dark terminal tile. Cream characters for the lock,
// red for the time left, faint dots for the screen behind.
//
// How: the lock is drawn as flat shapes into a hidden bitmap, then each character
// cell looks at how much of it is lock or red wedge and picks a denser or lighter
// character to match.
//
// Usage:
//   swift Icon/make-icon.swift Icon/icon-1024.png          (Mac icon, 1024×1024)
//   swift Icon/make-icon.swift --android android/app/src/main/res
//   swift Icon/make-icon.swift --banner Icon/banner.png      (README header, 1600×520)
import AppKit
import CoreGraphics
import CoreText

func rgb(_ hex: UInt32, _ a: CGFloat = 1) -> CGColor {
    CGColor(red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: a)
}
let screen = rgb(0x171513)
let cream = rgb(0xEFE5CF)
let red = rgb(0xE5432A)

// MARK: - The lock as flat shapes (hidden; only sampled)

enum Ink: UInt8 { case none = 0, body = 1, wedge = 2, face = 3 }

/// The lock in a 1024 canvas, y down. Same geometry as the old flat icon.
func drawShapes(_ ctx: CGContext) {
    let c = CGPoint(x: 512, y: 600)
    let bodyR: CGFloat = 262, faceR: CGFloat = 200
    // Pure, far-apart colours, so colour management can't blur one region into another.
    func color(_ ink: Ink) -> CGColor {
        switch ink {
        case .body: CGColor(red: 1, green: 0, blue: 0, alpha: 1)
        case .wedge: CGColor(red: 0, green: 1, blue: 0, alpha: 1)
        case .face: CGColor(red: 0, green: 0, blue: 1, alpha: 1)
        case .none: CGColor(red: 0, green: 0, blue: 0, alpha: 0)
        }
    }
    func fill(_ ink: Ink) { ctx.setFillColor(color(ink)) }
    func stroke(_ ink: Ink) { ctx.setStrokeColor(color(ink)) }

    // Shackle.
    let shR: CGFloat = 150, top = c.y - 440
    stroke(.body); ctx.setLineWidth(78)
    let sh = CGMutablePath()
    sh.move(to: CGPoint(x: c.x - shR, y: c.y - 120))
    sh.addLine(to: CGPoint(x: c.x - shR, y: top + shR))
    sh.addArc(center: CGPoint(x: c.x, y: top + shR), radius: shR, startAngle: .pi, endAngle: 0, clockwise: false)
    sh.addLine(to: CGPoint(x: c.x + shR, y: c.y - 120))
    ctx.addPath(sh); ctx.strokePath()

    // Dial ring and face.
    fill(.body); ctx.fillEllipse(in: CGRect(x: c.x - bodyR, y: c.y - bodyR, width: bodyR * 2, height: bodyR * 2))
    fill(.face); ctx.fillEllipse(in: CGRect(x: c.x - faceR, y: c.y - faceR, width: faceR * 2, height: faceR * 2))

    // Time left: a wedge from 12 o'clock, 70% of the way round.
    let w = CGMutablePath()
    w.move(to: c)
    w.addArc(center: c, radius: 168, startAngle: -.pi / 2, endAngle: -.pi / 2 - .pi * 2 * 0.70, clockwise: true)
    w.closeSubpath()
    fill(.wedge); ctx.addPath(w); ctx.fillPath()

    // Hand to the wedge's edge, and the hub.
    let a = -CGFloat.pi / 2 - .pi * 2 * 0.70
    stroke(.body); ctx.setLineWidth(30); ctx.setLineCap(.round)
    ctx.move(to: c); ctx.addLine(to: CGPoint(x: c.x + cos(a) * 150, y: c.y + sin(a) * 150)); ctx.strokePath()
    fill(.body); ctx.fillEllipse(in: CGRect(x: c.x - 34, y: c.y - 34, width: 68, height: 68))
}

/// Category of every pixel of the 1024 canvas.
func shapeMap() -> (Int, Int) -> Ink {
    let n = 1024
    let ctx = CGContext(data: nil, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.setShouldAntialias(false)
    ctx.translateBy(x: 0, y: CGFloat(n)); ctx.scaleBy(x: 1, y: -1)
    drawShapes(ctx)
    // Copied out: the context's memory goes away when it does.
    let data = Array(UnsafeBufferPointer(start: ctx.data!.assumingMemoryBound(to: UInt8.self), count: n * n * 4))
    return { x, y in
        guard x >= 0, y >= 0, x < n, y < n else { return .none }
        // Memory rows run top to bottom; the drawing above was flipped to y-down to match.
        let i = (y * n + x) * 4
        guard data[i + 3] > 127 else { return .none }
        let (r, g, b) = (data[i], data[i + 1], data[i + 2])
        return r >= g && r >= b ? .body : (g >= b ? .wedge : .face)
    }
}

// MARK: - Characters

/// Light to dense. The lock picks from the dense end, the wedge from the middle.
let ramp = Array(" .:-=+*#%@")

struct Cell { var char: Character; var color: CGColor }

/// The icon as rows of coloured characters, `cols` wide over the square `area`.
func asciiGrid(cols: Int, area: CGRect, textured: Bool) -> (cells: [[Cell]], cellW: CGFloat, cellH: CGFloat) {
    let map = shapeMap()
    let cellW = area.width / CGFloat(cols)
    let cellH = cellW * 1.62            // monospace characters are tall
    let rows = Int(area.height / cellH)
    let top = area.minY + (area.height - CGFloat(rows) * cellH) / 2
    var grid: [[Cell]] = []
    for r in 0..<rows {
        var line: [Cell] = []
        for col in 0..<cols {
            var counts = [0, 0, 0, 0], total = 0
            let x0 = area.minX + CGFloat(col) * cellW, y0 = top + CGFloat(r) * cellH
            for sy in 0..<8 { for sx in 0..<6 {
                let ink = map(Int(x0 + (CGFloat(sx) + 0.5) * cellW / 6), Int(y0 + (CGFloat(sy) + 0.5) * cellH / 8))
                counts[Int(ink.rawValue)] += 1; total += 1
            } }
            let body = Double(counts[1]) / Double(total)
            let wedge = Double(counts[2]) / Double(total)
            let face = Double(counts[3]) / Double(total)
            func pick(_ coverage: Double, from lo: Int) -> Character {
                ramp[min(ramp.count - 1, lo + Int((coverage * Double(ramp.count - lo)).rounded(.down)))]
            }
            if body >= wedge && body > 0.12 {
                line.append(Cell(char: pick(body, from: 4), color: cream))
            } else if wedge > 0.12 {
                line.append(Cell(char: pick(wedge, from: 3), color: red))
            } else if face > 0.5 {
                line.append(Cell(char: (r + col) % 2 == 0 ? "." : " ", color: rgb(0xEFE5CF, 0.30)))
            } else {
                line.append(Cell(char: textured && (r % 2 == 0) && (col % 3 == 0) ? "." : " ", color: rgb(0xEFE5CF, 0.10)))
            }
        }
        grid.append(line)
    }
    return (grid, cellW, cellH)
}

/// Draws the characters. `ctx` has its origin at the bottom left (CoreText's way up).
func drawGrid(_ ctx: CGContext, canvas: CGFloat, cols: Int, area: CGRect, textured: Bool) {
    let (grid, cellW, cellH) = asciiGrid(cols: cols, area: area, textured: textured)
    let font = CTFontCreateWithName("Menlo-Bold" as CFString, cellW / 0.602, nil)
    let top = area.minY + (area.height - CGFloat(grid.count) * cellH) / 2
    for (r, line) in grid.enumerated() {
        for (col, cell) in line.enumerated() where cell.char != " " {
            let s = NSAttributedString(string: String(cell.char), attributes: [
                NSAttributedString.Key(kCTFontAttributeName as String): font,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): cell.color,
            ])
            let ln = CTLineCreateWithAttributedString(s)
            // Baseline about a quarter of the way up the cell.
            let yDown = top + CGFloat(r + 1) * cellH - cellH * 0.30
            ctx.textPosition = CGPoint(x: area.minX + CGFloat(col) * cellW, y: canvas - yDown)
            CTLineDraw(ln, ctx)
        }
    }
}

func newContext(_ n: Int, height: Int? = nil) -> CGContext {
    CGContext(data: nil, width: n, height: height ?? n, bitsPerComponent: 8, bytesPerRow: 0,
              space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
}

func save(_ ctx: CGContext, _ path: String) {
    let rep = NSBitmapImageRep(cgImage: ctx.makeImage()!)
    try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: path))
}

// MARK: - Mac icon

func macIcon(_ path: String) {
    let n: CGFloat = 1024
    let ctx = newContext(Int(n))
    // macOS icon grid: 824 rounded square centred in 1024.
    let tile = CGRect(x: 100, y: 100, width: 824, height: 824)
    let tilePath = CGPath(roundedRect: tile, cornerWidth: 185, cornerHeight: 185, transform: nil)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -10), blur: 28, color: rgb(0x000000, 0.35))
    ctx.addPath(tilePath); ctx.setFillColor(screen); ctx.fillPath()
    ctx.restoreGState()
    ctx.saveGState()
    ctx.addPath(tilePath); ctx.clip()
    // A faint glow from the top, like an old screen.
    let glow = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!,
                          colors: [rgb(0x2A2622), rgb(0x171513)] as CFArray, locations: [0, 1])!
    ctx.drawRadialGradient(glow, startCenter: CGPoint(x: 512, y: 700), startRadius: 0,
                           endCenter: CGPoint(x: 512, y: 700), endRadius: 560, options: [])
    drawGrid(ctx, canvas: n, cols: 44, area: CGRect(x: 130, y: 118, width: 764, height: 764), textured: true)
    // Scanlines.
    ctx.setFillColor(rgb(0x000000, 0.10))
    for y in stride(from: 100, to: 924, by: 6) { ctx.fill(CGRect(x: 100, y: CGFloat(y), width: 824, height: 2)) }
    ctx.restoreGState()
    ctx.addPath(tilePath); ctx.setStrokeColor(rgb(0xEFE5CF, 0.10)); ctx.setLineWidth(3); ctx.strokePath()
    save(ctx, path)
}

// MARK: - Android adaptive icon layers

func androidIcons(_ resDir: String) {
    let densities: [(String, Int)] = [("mdpi", 108), ("hdpi", 162), ("xhdpi", 216), ("xxhdpi", 324), ("xxxhdpi", 432)]
    for (name, px) in densities {
        let dir = "\(resDir)/mipmap-\(name)"
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        // Draw at 1024 and scale down, so the characters match the Mac icon.
        let big = newContext(1024)
        // Safe zone: the middle 66% of the 108dp canvas.
        drawGrid(big, canvas: 1024, cols: 40, area: CGRect(x: 190, y: 190, width: 644, height: 644), textured: false)
        let fg = newContext(px)
        fg.interpolationQuality = .high
        fg.draw(big.makeImage()!, in: CGRect(x: 0, y: 0, width: px, height: px))
        save(fg, "\(dir)/ic_launcher_foreground.png")
        let bg = newContext(px)
        bg.setFillColor(screen); bg.fill(CGRect(x: 0, y: 0, width: px, height: px))
        save(bg, "\(dir)/ic_launcher_background.png")
    }
}

// MARK: - README banner

/// Draws `text` with its left edge at x and baseline at y (origin bottom left).
func drawText(_ ctx: CGContext, _ text: String, font: String, size: CGFloat, color: CGColor, x: CGFloat, y: CGFloat,
              kern: CGFloat = 0) -> CGFloat {
    let s = NSAttributedString(string: text, attributes: [
        NSAttributedString.Key(kCTFontAttributeName as String): CTFontCreateWithName(font as CFString, size, nil),
        NSAttributedString.Key(kCTForegroundColorAttributeName as String): color,
        NSAttributedString.Key(kCTKernAttributeName as String): kern,
    ])
    let line = CTLineCreateWithAttributedString(s)
    ctx.textPosition = CGPoint(x: x, y: y)
    CTLineDraw(line, ctx)
    return CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
}

func banner(_ path: String) {
    let w: CGFloat = 1600, h: CGFloat = 520
    let ctx = newContext(Int(w), height: Int(h))
    let tile = CGRect(x: 0, y: 0, width: w, height: h)
    let tilePath = CGPath(roundedRect: tile, cornerWidth: 36, cornerHeight: 36, transform: nil)
    ctx.addPath(tilePath); ctx.clip()
    ctx.setFillColor(screen); ctx.fill(tile)
    let glow = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!,
                          colors: [rgb(0x2A2622), rgb(0x171513)] as CFArray, locations: [0, 1])!
    ctx.drawRadialGradient(glow, startCenter: CGPoint(x: 330, y: 330), startRadius: 0,
                           endCenter: CGPoint(x: 330, y: 330), endRadius: 700, options: [])

    // The lock, drawn exactly like the icon, then placed on the left.
    let lock = newContext(1024)
    drawGrid(lock, canvas: 1024, cols: 44, area: CGRect(x: 130, y: 118, width: 764, height: 764), textured: false)
    ctx.interpolationQuality = .high
    ctx.draw(lock.makeImage()!, in: CGRect(x: 70, y: (h - 470) / 2, width: 470, height: 470))

    // Wordmark, with the app's blinking red cursor (drawn lit).
    let x: CGFloat = 600
    let wordW = drawText(ctx, "DEADBOLT", font: "Menlo-Bold", size: 138, color: cream, x: x, y: 268, kern: 4)
    ctx.setFillColor(red); ctx.fill(CGRect(x: x + wordW + 14, y: 262, width: 62, height: 14))
    _ = drawText(ctx, "a Mac blocker you can't stop early", font: "Menlo-Regular", size: 40,
                 color: rgb(0xEFE5CF, 0.78), x: x + 4, y: 186)
    _ = drawText(ctx, "+ on-device AI that blocks what's off-task", font: "Menlo-Regular", size: 30,
                 color: rgb(0xE5432A, 0.95), x: x + 4, y: 128)

    ctx.setFillColor(rgb(0x000000, 0.10))
    for y in stride(from: 0, to: Int(h), by: 6) { ctx.fill(CGRect(x: 0, y: CGFloat(y), width: w, height: 2)) }
    save(ctx, path)
}

let args = Array(CommandLine.arguments.dropFirst())
if args.first == "--banner" {
    banner(args.dropFirst().first ?? "Icon/banner.png")
} else if args.first == "--android" {
    androidIcons(args.dropFirst().first ?? "android/app/src/main/res")
} else {
    macIcon(args.first ?? "icon.png")
}
