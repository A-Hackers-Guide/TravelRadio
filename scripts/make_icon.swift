import AppKit
func render(dark: Bool, to path: String) {
    let s = 1024.0
    let img = NSImage(size: NSSize(width: s, height: s))
    img.lockFocus()
    let ctx = NSGraphicsContext.current!.cgContext
    let cs = CGColorSpaceCreateDeviceRGB()
    let colors = dark ? [NSColor(red:0.10,green:0.07,blue:0.20,alpha:1).cgColor, NSColor(red:0.02,green:0.02,blue:0.06,alpha:1).cgColor]
                      : [NSColor(red:1.0,green:0.55,blue:0.15,alpha:1).cgColor, NSColor(red:0.85,green:0.15,blue:0.45,alpha:1).cgColor, NSColor(red:0.35,green:0.12,blue:0.65,alpha:1).cgColor]
    let g = CGGradient(colorsSpace: cs, colors: colors as CFArray, locations: nil)!
    ctx.drawLinearGradient(g, start: CGPoint(x: 0, y: s), end: CGPoint(x: s, y: 0), options: [])
    // radio waves
    let center = CGPoint(x: s/2, y: s*0.56)
    ctx.setLineCap(.round)
    for (i, r) in [150.0, 250.0, 350.0].enumerated() {
        ctx.setStrokeColor(NSColor.white.withAlphaComponent(dark ? 0.9 - Double(i)*0.25 : 0.95 - Double(i)*0.2).cgColor)
        ctx.setLineWidth(46)
        ctx.addArc(center: center, radius: r, startAngle: .pi*0.22, endAngle: .pi*0.78, clockwise: false)
        ctx.strokePath()
    }
    // tower dot
    ctx.setFillColor(dark ? NSColor.orange.cgColor : NSColor.white.cgColor)
    ctx.fillEllipse(in: CGRect(x: center.x-62, y: center.y-62, width: 124, height: 124))
    // road
    ctx.setFillColor(NSColor.white.withAlphaComponent(dark ? 0.85 : 1).cgColor)
    let road = CGMutablePath()
    road.move(to: CGPoint(x: s*0.40, y: center.y-90)); road.addLine(to: CGPoint(x: s*0.60, y: center.y-90))
    road.addLine(to: CGPoint(x: s*0.80, y: 0)); road.addLine(to: CGPoint(x: s*0.20, y: 0)); road.closeSubpath()
    ctx.addPath(road); ctx.fillPath()
    ctx.setFillColor((dark ? NSColor(red:0.10,green:0.07,blue:0.20,alpha:1) : NSColor(red:0.85,green:0.25,blue:0.35,alpha:1)).cgColor)
    for y in stride(from: 40.0, to: center.y-120, by: 120) {
        let w = 26 - y/40
        ctx.fill(CGRect(x: s/2 - w/2, y: y, width: w, height: 60))
    }
    img.unlockFocus()
    let rep = NSBitmapImageRep(data: img.tiffRepresentation!)!
    try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: path))
}
render(dark: false, to: CommandLine.arguments[1])
render(dark: true, to: CommandLine.arguments[2])
