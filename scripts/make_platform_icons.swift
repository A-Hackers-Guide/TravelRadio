// Renders the TravelRadio icon art for tvOS (layered, wide) and visionOS (layered, round).
// usage: swift make_platform_icons.swift <layer: back|front|full> <width> <height> <out.png>
import AppKit

let args = CommandLine.arguments
let layer = args[1]
let W = Double(args[2])!, H = Double(args[3])!
let out = args[4]

let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(W), pixelsHigh: Int(H), bitsPerSample: 8, samplesPerPixel: 4,
                           hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
let ctx = NSGraphicsContext.current!.cgContext
let cs = CGColorSpaceCreateDeviceRGB()

if layer != "front" {
    let colors = [NSColor(red: 1.0, green: 0.55, blue: 0.15, alpha: 1).cgColor, NSColor(red: 0.85, green: 0.15, blue: 0.45, alpha: 1).cgColor,
                  NSColor(red: 0.35, green: 0.12, blue: 0.65, alpha: 1).cgColor]
    let g = CGGradient(colorsSpace: cs, colors: colors as CFArray, locations: nil)!
    ctx.drawLinearGradient(g, start: CGPoint(x: 0, y: H), end: CGPoint(x: W, y: 0), options: [])
}
if layer != "back" {
    // Art is drawn in a square of side S centred in the canvas.
    let S = min(W, H)
    let ox = (W - S) / 2, oy = (H - S) / 2
    let k = S / 1024
    let center = CGPoint(x: ox + S / 2, y: oy + S * 0.56)
    ctx.setLineCap(.round)
    for (i, r) in [150.0, 250.0, 350.0].enumerated() {
        ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.95 - Double(i) * 0.2).cgColor)
        ctx.setLineWidth(46 * k)
        ctx.addArc(center: center, radius: r * k, startAngle: .pi * 0.22, endAngle: .pi * 0.78, clockwise: false)
        ctx.strokePath()
    }
    ctx.setFillColor(NSColor.white.cgColor)
    ctx.fillEllipse(in: CGRect(x: center.x - 62 * k, y: center.y - 62 * k, width: 124 * k, height: 124 * k))
    let road = CGMutablePath()
    road.move(to: CGPoint(x: ox + S * 0.40, y: center.y - 90 * k)); road.addLine(to: CGPoint(x: ox + S * 0.60, y: center.y - 90 * k))
    road.addLine(to: CGPoint(x: ox + S * 0.80, y: oy)); road.addLine(to: CGPoint(x: ox + S * 0.20, y: oy)); road.closeSubpath()
    ctx.addPath(road); ctx.fillPath()
    ctx.setFillColor(NSColor(red: 0.85, green: 0.25, blue: 0.35, alpha: 1).cgColor)
    for y in stride(from: 40.0, to: 1024 * 0.56 - 120, by: 120) {
        let w = (26 - y / 40) * k
        ctx.fill(CGRect(x: ox + S / 2 - w / 2, y: oy + y * k, width: w, height: 60 * k))
    }
}
NSGraphicsContext.restoreGraphicsState()
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
