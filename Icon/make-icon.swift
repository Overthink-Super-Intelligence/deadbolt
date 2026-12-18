// Draws the Deadbolt icon: a padlock whose body is a focus-timer dial.
// Flat shapes, three inks, slight print misregistration and paper grain.
// Usage: swift Icon/make-icon.swift <output.png>
import AppKit
import CoreGraphics

let size: CGFloat = 1024
let out = CommandLine.arguments.dropFirst().first ?? "icon.png"

func rgb(_ hex: UInt32, _ a: CGFloat = 1) -> CGColor {
    CGColor(red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: a)
}
let paper = rgb(0xEFE5CF)
let ink = rgb(0x1E1C1A)
let red = rgb(0xE5432A)

let cs = CGColorSpace(name: CGColorSpace.sRGB)!
let ctx = CGContext(data: nil, width: Int(size), height: Int(size), bitsPerComponent: 8, bytesPerRow: 0,
                    space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
// Top-left origin, y down — easier to think in.
ctx.translateBy(x: 0, y: size)
ctx.scaleBy(x: 1, y: -1)

// macOS icon grid: 824pt rounded square centred in 1024, ~185 corner radius.
let tile = CGRect(x: 100, y: 100, width: 824, height: 824)
let tilePath = CGPath(roundedRect: tile, cornerWidth: 185, cornerHeight: 185, transform: nil)

// Soft drop shadow under the tile, like the system icons.
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: 10), blur: 28, color: rgb(0x000000, 0.28))
ctx.addPath(tilePath); ctx.setFillColor(paper); ctx.fillPath()
ctx.restoreGState()

ctx.saveGState()
ctx.addPath(tilePath); ctx.clip()
ctx.setFillColor(paper); ctx.fill(tile)

let c = CGPoint(x: 512, y: 612)   // dial centre
let bodyR: CGFloat = 250            // outer ink ring
let faceR: CGFloat = 202            // paper face

// Shackle: a thick U that disappears into the dial.
let shackleW: CGFloat = 66
let shackleR: CGFloat = 116         // centreline radius
let shackleTop = c.y - 412
ctx.setStrokeColor(ink)
ctx.setLineWidth(shackleW)
ctx.setLineCap(.butt)
let shackle = CGMutablePath()
shackle.move(to: CGPoint(x: c.x - shackleR, y: c.y - 120))
shackle.addLine(to: CGPoint(x: c.x - shackleR, y: shackleTop + shackleR))
shackle.addArc(center: CGPoint(x: c.x, y: shackleTop + shackleR), radius: shackleR,
               startAngle: .pi, endAngle: 0, clockwise: false)
shackle.addLine(to: CGPoint(x: c.x + shackleR, y: c.y - 120))
ctx.addPath(shackle); ctx.strokePath()

// Dial body.
ctx.setFillColor(ink)
ctx.fillEllipse(in: CGRect(x: c.x - bodyR, y: c.y - bodyR, width: bodyR * 2, height: bodyR * 2))
ctx.setFillColor(paper)
ctx.fillEllipse(in: CGRect(x: c.x - faceR, y: c.y - faceR, width: faceR * 2, height: faceR * 2))

// Time left: a red wedge from 12 o'clock, printed a hair off-register.
let wedgeR: CGFloat = 168
let start = -CGFloat.pi / 2
let sweep = CGFloat.pi * 2 * 0.70
let wedge = CGMutablePath()
let off = CGPoint(x: c.x + 7, y: c.y + 5)
wedge.move(to: off)
wedge.addArc(center: off, radius: wedgeR, startAngle: start, endAngle: start - sweep, clockwise: true)
wedge.closeSubpath()
ctx.setFillColor(red)
ctx.addPath(wedge); ctx.fillPath()

// Minute ticks (60 thin, 12 heavy), printed over the red.
for i in 0..<60 {
    let a = CGFloat(i) / 60 * .pi * 2 - .pi / 2
    let major = i % 5 == 0
    let r1: CGFloat = major ? 172 : 184
    let r2: CGFloat = 193
    ctx.setLineWidth(major ? 13 : 5)
    ctx.setLineCap(.butt)
    ctx.move(to: CGPoint(x: c.x + cos(a) * r1, y: c.y + sin(a) * r1))
    ctx.addLine(to: CGPoint(x: c.x + cos(a) * r2, y: c.y + sin(a) * r2))
    ctx.setStrokeColor(ink)
    ctx.strokePath()
}

// Hand along the wedge's edge + hub.
let handA = start - sweep
ctx.setStrokeColor(ink); ctx.setLineWidth(18); ctx.setLineCap(.round)
ctx.move(to: c)
ctx.addLine(to: CGPoint(x: c.x + cos(handA) * 142, y: c.y + sin(handA) * 142))
ctx.strokePath()
ctx.setFillColor(ink)
ctx.fillEllipse(in: CGRect(x: c.x - 30, y: c.y - 30, width: 60, height: 60))
ctx.setFillColor(paper)
ctx.fillEllipse(in: CGRect(x: c.x - 10, y: c.y - 10, width: 20, height: 20))

// Paper grain: tiny light and dark specks, seeded so the icon is reproducible.
var seed: UInt64 = 0x4D6163426C6F636B
func rand() -> CGFloat {
    seed = seed &* 6364136223846793005 &+ 1442695040888963407
    return CGFloat(seed >> 33) / CGFloat(1 << 31)
}
for _ in 0..<26000 {
    let x = tile.minX + rand() * tile.width
    let y = tile.minY + rand() * tile.height
    let s = 1 + rand() * 2.2
    ctx.setFillColor(rand() < 0.5 ? rgb(0x000000, 0.05) : rgb(0xFFFFFF, 0.07))
    ctx.fill(CGRect(x: x, y: y, width: s, height: s))
}
ctx.restoreGState()

let img = ctx.makeImage()!
let rep = NSBitmapImageRep(cgImage: img)
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
print("wrote \(out)")
