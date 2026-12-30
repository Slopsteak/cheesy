import AppKit
import CoreGraphics

// Draws the app icon: a slice of Swiss cheese filling the whole 1024 px canvas.
//
// macOS 26+ masks a full-bleed, fully opaque square to its own icon shape. Anything with
// transparent margins or see-through cutouts is placed on a dark plate instead, so this icon
// is opaque edge to edge, and holes at the edges are drawn as cavities running off the edge.
//
//   swiftc Tools/AppIcon.swift -o /tmp/appicon && /tmp/appicon icon.png
let S: CGFloat = 1024
let cs = CGColorSpace(name: CGColorSpace.sRGB)!
let ctx = CGContext(data: nil, width: Int(S), height: Int(S), bitsPerComponent: 8, bytesPerRow: 0, space: cs,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
func rgb(_ hex: UInt32, _ a: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: a)
}
func gradient(_ colors: [CGColor], _ locs: [CGFloat]? = nil) -> CGGradient {
    CGGradient(colorsSpace: cs, colors: colors as CFArray, locations: locs)!
}
func circle(_ c: CGPoint, _ r: CGFloat) -> CGRect { CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r) }

// (center, radius); CG origin is bottom-left. Edge holes are centred on or near an edge.
let holes: [(CGPoint, CGFloat)] = [
    // Running off the edges
    (CGPoint(x: -10, y: 570), 108),   // left
    (CGPoint(x: 745, y: 1030), 92),   // top
    (CGPoint(x: 1035, y: 345), 124),  // right
    (CGPoint(x: 325, y: -12), 82),    // bottom
    // Face
    (CGPoint(x: 360, y: 735), 128),
    (CGPoint(x: 670, y: 575), 88),
    (CGPoint(x: 460, y: 375), 158),
    (CGPoint(x: 185, y: 285), 62),
    (CGPoint(x: 780, y: 815), 50),
    (CGPoint(x: 745, y: 140), 68),
    (CGPoint(x: 205, y: 880), 38),
    (CGPoint(x: 860, y: 600), 32),
]

let canvas = CGRect(x: 0, y: 0, width: S, height: S)
// Cheese body, fully opaque.
ctx.drawLinearGradient(gradient([rgb(0xFFE27E), rgb(0xFBCB4C), rgb(0xF0AF38)], [0, 0.55, 1]),
                       start: CGPoint(x: 0, y: S), end: .zero, options: [])
// Soft sheen fading out toward the middle.
ctx.drawLinearGradient(gradient([rgb(0xFFFFFF, 0.18), rgb(0xFFFFFF, 0)]),
                       start: CGPoint(x: 0, y: S), end: CGPoint(x: 0, y: S * 0.45), options: [])

// Holes: cavities, shadowed along the top wall and lit along the bottom rim.
for (c, r) in holes {
    ctx.saveGState()
    ctx.addEllipse(in: circle(c, r)); ctx.clip()
    ctx.drawLinearGradient(gradient([rgb(0xC3801A), rgb(0xE0A231), rgb(0xF6CB5A)], [0, 0.5, 1]),
                           start: CGPoint(x: c.x, y: c.y + r), end: CGPoint(x: c.x, y: c.y - r), options: [])
    // Inner shadow: a thick ring just outside the hole casts shade onto its top wall.
    ctx.setShadow(offset: CGSize(width: 0, height: -r * 0.12), blur: r * 0.35, color: rgb(0x7A4A0A, 0.55))
    ctx.setStrokeColor(rgb(0x000000)); ctx.setLineWidth(r)
    ctx.strokeEllipse(in: circle(c, r * 1.5))
    ctx.restoreGState()
    // Bright lower lip.
    ctx.saveGState()
    ctx.clip(to: canvas)
    ctx.addArc(center: c, radius: r - 3, startAngle: .pi * 1.15, endAngle: .pi * 1.85, clockwise: false)
    ctx.setStrokeColor(rgb(0xFFF3C4, 0.75)); ctx.setLineWidth(max(3, r * 0.06)); ctx.setLineCap(.round)
    ctx.strokePath()
    ctx.restoreGState()
}

// Flatten onto opaque pixels (no alpha anywhere) so macOS treats it as full-bleed.
let flat = CGContext(data: nil, width: Int(S), height: Int(S), bitsPerComponent: 8, bytesPerRow: 0, space: cs,
                     bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
flat.setFillColor(rgb(0xFBCB4C)); flat.fill(canvas)
flat.draw(ctx.makeImage()!, in: canvas)
let rep = NSBitmapImageRep(cgImage: flat.makeImage()!)
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
