// Draws the app icon (three gauges, as in the menu bar item) into an .iconset folder for iconutil.
// Run scripts/make-icon.sh.
import AppKit

let out = CommandLine.arguments[1]
try? FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)

func drawIcon(in canvas: CGFloat) {
    // macOS icon grid: an 824-unit rounded square centred in 1024, with room for the shadow.
    let u = canvas / 1024
    let body = NSRect(x: 100 * u, y: 100 * u, width: 824 * u, height: 824 * u)
    let shape = NSBezierPath(roundedRect: body, xRadius: 185 * u, yRadius: 185 * u)

    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.3)
    shadow.shadowBlurRadius = 20 * u
    shadow.shadowOffset = NSSize(width: 0, height: -8 * u)
    shadow.set()
    NSColor.black.setFill()
    shape.fill()
    NSGraphicsContext.restoreGraphicsState()

    NSGraphicsContext.saveGraphicsState()
    shape.addClip()
    NSGradient(colors: [NSColor(srgbRed: 0.16, green: 0.18, blue: 0.36, alpha: 1),
                        NSColor(srgbRed: 0.08, green: 0.08, blue: 0.16, alpha: 1)])!.draw(in: body, angle: -90)
    // soft glow at the top
    let glowCenter = NSPoint(x: body.midX, y: body.maxY)
    NSGradient(starting: NSColor.white.withAlphaComponent(0.14), ending: NSColor.white.withAlphaComponent(0))!
        .draw(fromCenter: glowCenter, radius: 0, toCenter: glowCenter, radius: 560 * u, options: [])

    // Three gauges: CPU (blue), RAM (purple), disk (teal), each a track with a filled part.
    let gauges: [(NSColor, NSColor, CGFloat)] = [
        (NSColor(srgbRed: 0.25, green: 0.62, blue: 1.0, alpha: 1), NSColor(srgbRed: 0.10, green: 0.42, blue: 1.0, alpha: 1), 0.58),
        (NSColor(srgbRed: 0.86, green: 0.45, blue: 1.0, alpha: 1), NSColor(srgbRed: 0.62, green: 0.25, blue: 0.95, alpha: 1), 0.80),
        (NSColor(srgbRed: 0.30, green: 0.92, blue: 0.86, alpha: 1), NSColor(srgbRed: 0.08, green: 0.72, blue: 0.74, alpha: 1), 0.40),
    ]
    let barW = 118 * u, gap = 74 * u, barH = 500 * u
    let totalW = barW * 3 + gap * 2
    var x = body.midX - totalW / 2
    let y = body.midY - barH / 2 - 10 * u
    for (top, bottom, fraction) in gauges {
        let track = NSRect(x: x, y: y, width: barW, height: barH)
        NSColor.white.withAlphaComponent(0.10).setFill()
        NSBezierPath(roundedRect: track, xRadius: barW / 2, yRadius: barW / 2).fill()
        let fill = NSRect(x: x, y: y, width: barW, height: barH * fraction)
        NSGradient(starting: bottom, ending: top)!.draw(in: NSBezierPath(roundedRect: fill, xRadius: barW / 2, yRadius: barW / 2), angle: 90)
        x += barW + gap
    }

    // a thin highlight on the rim
    NSGraphicsContext.restoreGraphicsState()
    NSColor.white.withAlphaComponent(0.12).setStroke()
    let rim = NSBezierPath(roundedRect: body.insetBy(dx: 1.5 * u, dy: 1.5 * u), xRadius: 184 * u, yRadius: 184 * u)
    rim.lineWidth = 3 * u
    rim.stroke()
}

for points in [16, 32, 128, 256, 512] {
    for factor in [1, 2] {
        let px = points * factor
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
                                   hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        drawIcon(in: CGFloat(px))
        NSGraphicsContext.restoreGraphicsState()
        let name = factor == 1 ? "icon_\(points)x\(points).png" : "icon_\(points)x\(points)@2x.png"
        try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out).appendingPathComponent(name))
    }
}
