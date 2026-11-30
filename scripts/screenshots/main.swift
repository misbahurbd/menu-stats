// Renders the README images from the app's own drawing code (menuBarImage and StatsView) with sample
// numbers, so the pictures always match what the app draws. Run scripts/screenshots.sh.
import AppKit

_ = NSApplication.shared
let outDir = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "docs/images"
try? FileManager.default.createDirectory(atPath: outDir, withIntermediateDirectories: true)

let light = NSAppearance(named: .aqua)!
let dark = NSAppearance(named: .darkAqua)!
let scale: CGFloat = 2
let barH: CGFloat = 26

// MARK: Sample data

struct Sample {
    var cpu: Double, cpuUser: Double, ram: Double, ramTotal = 16.0, diskUsed: Double, diskTotal = 494.4
    var load: Double, swap: Double, pressure: Int32

    var diskFraction: Double { diskUsed / diskTotal }
    func pct(_ f: Double) -> Int { Int((f * 100).rounded()) }
    // The default menu bar: the share in use for each metric.
    var metrics: [Metric] {
        [Metric(label: "CPU", value: "\(pct(cpu))%", widest: "100%", gauge: pct(cpu), level: .cpu(cpu)),
         Metric(label: "RAM", value: "\(pct(ram / ramTotal))%", widest: "100%", gauge: pct(ram / ramTotal), level: .memory(pressure: pressure)),
         Metric(label: "DISK", value: "\(pct(diskFraction))%", widest: "100%", gauge: pct(diskFraction), level: .disk(diskFraction))]
    }
    // Customized in Settings: memory used and available, disk available.
    var customMetrics: [Metric] {
        let gib = 1_073_741_824.0, gb = 1_000_000_000.0
        return [Metric(label: "CPU", value: "\(pct(cpu))%", widest: "100%", gauge: pct(cpu), level: .cpu(cpu)),
                Metric(label: "RAM USED", value: Format.short(ram * gib, binary: true), widest: "88.8G", gauge: pct(ram / ramTotal),
                       level: .memory(pressure: pressure)),
                Metric(label: "RAM FREE", value: Format.short((ramTotal - ram) * gib, binary: true), widest: "88.8G", gauge: nil,
                       level: .memory(pressure: pressure)),
                Metric(label: "DISK FREE", value: Format.short((diskTotal - diskUsed) * gb), widest: "88.8G", gauge: pct(diskFraction),
                       level: .disk(diskFraction))]
    }

    var snapshot: StatsView.Snapshot {
        let gib = 1_073_741_824.0, gb = 1_000_000_000.0
        var s = StatsView.Snapshot()
        s.cpuUser = cpuUser; s.cpuSystem = cpu - cpuUser; s.cpuReady = true
        s.coreCount = 10
        s.cores = (0..<10).map { (i: Int) -> Double in
            let shape: Double = i < 4 ? 1.5 - Double(i) * 0.12 : 0.35 + 0.08 * Double(i % 3)
            return min(1, max(0.02, cpu * shape))
        }
        s.load = load
        s.uptime = 3 * 86400 + 4 * 3600 + 12 * 60
        // Two minutes sampled every 2 s, as while the popover is closed.
        for t in stride(from: 0.0, through: historyWindow, by: 2) {
            let v = cpu * (0.55 + 0.35 * sin(t / 8.6) + 0.2 * sin(t / 3.4 + 1) + (t > 88 ? 0.25 : 0))
            s.cpuHistory.add(t, min(0.95, max(0.03, v)))
            let burst = (t > 30 && t < 52) || t > 104 ? 1.0 : 0.0
            let down = 40_000 + 2_400_000 * burst * (0.7 + 0.3 * sin(t / 2.1)) + 60_000 * (1 + sin(t / 5))
            let up = 15_000 + 300_000 * burst * (0.6 + 0.4 * cos(t / 3.3)) + 20_000 * (1 + cos(t / 7))
            s.netHistory.add(t, down, up)
        }
        s.netDown = s.netHistory.points.last?.a; s.netUp = s.netHistory.points.last?.b
        s.memUsed = ram * gib; s.memTotal = ramTotal * gib
        s.swap = swap * gib; s.pressure = pressure
        s.diskUsed = diskUsed * gb; s.diskTotal = diskTotal * gb
        s.diskRead = 3_200_000; s.diskWrite = 840_000
        s.battery = Battery(charge: 0.78, charging: false, onAC: false, charged: false, minutes: 312, cycles: 214)
        return s
    }
}

let typical = Sample(cpu: 0.42, cpuUser: 0.30, ram: 11.4, diskUsed: 245.3, load: 4.2, swap: 0.4, pressure: 1)

// MARK: Drawing helpers

// Draws into a flipped (top-left origin) canvas at 2x and writes a PNG.
func canvas(_ size: NSSize, _ name: String, _ draw: () -> Void) {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * scale), pixelsHigh: Int(size.height * scale),
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = size
    let ctx = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx.cgContext, flipped: true)
    let flip = NSAffineTransform()
    flip.translateX(by: 0, yBy: size.height)
    flip.scaleX(by: 1, yBy: -1)
    flip.concat()
    draw()
    NSGraphicsContext.restoreGraphicsState()
    let url = URL(fileURLWithPath: outDir).appendingPathComponent(name)
    try! rep.representation(using: .png, properties: [:])!.write(to: url)
    print("wrote", url.path)
}

func wallpaper(_ rect: NSRect, dark isDark: Bool) {
    let colors: [NSColor] = isDark
        ? [NSColor(srgbRed: 0.10, green: 0.11, blue: 0.22, alpha: 1), NSColor(srgbRed: 0.20, green: 0.12, blue: 0.30, alpha: 1)]
        : [NSColor(srgbRed: 0.78, green: 0.85, blue: 0.99, alpha: 1), NSColor(srgbRed: 0.96, green: 0.84, blue: 0.93, alpha: 1)]
    NSGradient(starting: colors[0], ending: colors[1])!.draw(in: rect, angle: -35)
    // two soft glows
    for (c, x, y, r) in [(isDark ? NSColor.systemIndigo : NSColor.white, 0.25, 0.75, 0.55),
                         (isDark ? NSColor.systemPink : NSColor.systemYellow, 0.85, 0.2, 0.45)] {
        let center = NSPoint(x: rect.minX + rect.width * x, y: rect.minY + rect.height * y)
        let radius = rect.width * r
        NSGradient(starting: c.withAlphaComponent(isDark ? 0.22 : 0.35), ending: c.withAlphaComponent(0))!
            .draw(fromCenter: center, radius: 0, toCenter: center, radius: radius, options: [])
    }
}

func menuBar(_ rect: NSRect, dark isDark: Bool) {
    (isDark ? NSColor.black.withAlphaComponent(0.35) : NSColor.white.withAlphaComponent(0.5)).setFill()
    rect.fill()
}

// Draws menu bar text and symbols at the right edge, returns the x where they start.
func trailingItems(_ rect: NSRect, clock: String) -> CGFloat {
    let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 13, weight: .medium),
                                                .foregroundColor: NSColor.labelColor]
    let size = (clock as NSString).size(withAttributes: attrs)
    var x = rect.maxX - 14 - size.width
    (clock as NSString).draw(at: NSPoint(x: x, y: rect.midY - size.height / 2), withAttributes: attrs)
    for symbol in ["wifi", "magnifyingglass"] {
        let config = NSImage.SymbolConfiguration(pointSize: 13, weight: .medium)
            .applying(.init(paletteColors: [NSColor.labelColor]))
        guard let img = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?.withSymbolConfiguration(config) else { continue }
        x -= 16 + img.size.width
        img.draw(in: NSRect(x: x, y: rect.midY - img.size.height / 2, width: img.size.width, height: img.size.height),
                 from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
    }
    return x
}

// Draws the MenuStats item ending at maxX, with a hover pill when highlighted; returns its rect.
@discardableResult
func statusItem(_ metrics: [Metric], maxX: CGFloat, in bar: NSRect, highlighted: Bool) -> NSRect {
    let image = menuBarImage(metrics)
    let w = image.size.width + 16
    let rect = NSRect(x: maxX - w, y: bar.minY, width: w, height: bar.height)
    if highlighted {
        NSColor.labelColor.withAlphaComponent(0.12).setFill()
        NSBezierPath(roundedRect: rect.insetBy(dx: 0, dy: 3), xRadius: 6, yRadius: 6).fill()
    }
    image.draw(in: NSRect(x: rect.minX + 8, y: rect.midY - image.size.height / 2, width: image.size.width, height: image.size.height),
               from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
    return rect
}

// The real popover content view, rendered with its buttons.
func popoverContent(_ snapshot: StatsView.Snapshot, _ appearance: NSAppearance, settings: Bool = false) -> NSBitmapImageRep {
    let view = StatsView()
    view.showsBattery = true
    view.snapshot = snapshot
    view.setLogin(on: true, available: true)
    if settings {
        var p = Preferences()
        p.memory = [.percent, .used, .available]
        p.disk = [.available]
        view.preferences = p
        view.showSettings()
    }
    let window = NSWindow(contentRect: view.bounds, styleMask: .borderless, backing: .buffered, defer: false)
    window.appearance = appearance
    window.contentView = view
    view.layoutSubtreeIfNeeded()
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(view.bounds.width * scale), pixelsHigh: Int(view.bounds.height * scale),
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = view.bounds.size
    appearance.performAsCurrentDrawingAppearance { view.cacheDisplay(in: view.bounds, to: rep) }
    return rep
}

// Popover chrome (shadow, rounded body, arrow) around the content, arrow pointing at arrowX.
func popover(_ snapshot: StatsView.Snapshot, _ appearance: NSAppearance, top: CGFloat, centerX: CGFloat, arrowX: CGFloat?,
             settings: Bool = false) {
    let isDark = appearance.name == .darkAqua
    let content = popoverContent(snapshot, appearance, settings: settings)
    let arrowH: CGFloat = 9, arrowW: CGFloat = 20
    let body = NSRect(x: centerX - content.size.width / 2, y: top + arrowH, width: content.size.width, height: content.size.height)
    let path = NSBezierPath(roundedRect: body, xRadius: 12, yRadius: 12)
    if let arrowX {
    let ax = min(max(arrowX, body.minX + 24), body.maxX - 24)
    let arrow = NSBezierPath()
    arrow.move(to: NSPoint(x: ax - arrowW / 2, y: body.minY + 0.5))
    arrow.curve(to: NSPoint(x: ax, y: top), controlPoint1: NSPoint(x: ax - 4, y: body.minY), controlPoint2: NSPoint(x: ax - 2, y: top))
    arrow.curve(to: NSPoint(x: ax + arrowW / 2, y: body.minY + 0.5), controlPoint1: NSPoint(x: ax + 2, y: top), controlPoint2: NSPoint(x: ax + 4, y: body.minY))
    arrow.close()
    path.append(arrow)
    }

    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowColor = NSColor.black.withAlphaComponent(isDark ? 0.55 : 0.22)
    shadow.shadowBlurRadius = 28
    shadow.shadowOffset = NSSize(width: 0, height: -10)
    shadow.set()
    (isDark ? NSColor(white: 0.17, alpha: 0.97) : NSColor(white: 0.975, alpha: 0.97)).setFill()
    path.fill()
    NSGraphicsContext.restoreGraphicsState()
    (isDark ? NSColor.white.withAlphaComponent(0.12) : NSColor.black.withAlphaComponent(0.1)).setStroke()
    path.lineWidth = 0.5
    path.stroke()

    content.draw(in: body, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
}

// MARK: Images

// Hero: the menu bar with the item hovered and its popover open.
for (appearance, suffix) in [(light, "light"), (dark, "dark")] {
    let size = NSSize(width: 640, height: 600)
    canvas(size, "hero-\(suffix).png") {
        appearance.performAsCurrentDrawingAppearance {
            let isDark = appearance === dark
            let full = NSRect(origin: .zero, size: size)
            wallpaper(full, dark: isDark)
            let bar = NSRect(x: 0, y: 0, width: size.width, height: barH)
            menuBar(bar, dark: isDark)
            let start = trailingItems(bar, clock: "Fri 27 Nov  10:30")
            let item = statusItem(typical.metrics, maxX: start - 10, in: bar, highlighted: true)
            popover(typical.snapshot, appearance, top: bar.maxY + 3, centerX: item.midX - 40, arrowX: item.midX)
        }
    }
}

// The menu bar item under three loads.
let states: [(String, Sample)] = [
    ("Idle", Sample(cpu: 0.04, cpuUser: 0.03, ram: 7.8, diskUsed: 245.3, load: 0.6, swap: 0, pressure: 1)),
    ("Building", Sample(cpu: 0.81, cpuUser: 0.62, ram: 12.6, diskUsed: 451.0, load: 9.1, swap: 0.8, pressure: 1)),
    ("Heavy test run", Sample(cpu: 0.97, cpuUser: 0.71, ram: 15.2, diskUsed: 474.6, load: 24.8, swap: 5.1, pressure: 4)),
    ("Used and free (Settings)", typical),
]
for (appearance, suffix) in [(light, "light"), (dark, "dark")] {
    let rowH: CGFloat = 34, gap: CGFloat = 12, pad: CGFloat = 20
    let size = NSSize(width: 520, height: pad * 2 + CGFloat(states.count) * rowH + CGFloat(states.count - 1) * gap)
    canvas(size, "states-\(suffix).png") {
        appearance.performAsCurrentDrawingAppearance {
            let isDark = appearance === dark
            wallpaper(NSRect(origin: .zero, size: size), dark: isDark)
            for (i, (title, sample)) in states.enumerated() {
                let row = NSRect(x: pad, y: pad + CGFloat(i) * (rowH + gap), width: size.width - pad * 2, height: rowH)
                let path = NSBezierPath(roundedRect: row, xRadius: 9, yRadius: 9)
                (isDark ? NSColor.black.withAlphaComponent(0.4) : NSColor.white.withAlphaComponent(0.6)).setFill()
                path.fill()
                let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 13, weight: .semibold),
                                                            .foregroundColor: NSColor.labelColor]
                let ts = (title as NSString).size(withAttributes: attrs)
                (title as NSString).draw(at: NSPoint(x: row.minX + 14, y: row.midY - ts.height / 2), withAttributes: attrs)
                statusItem(i == states.count - 1 ? sample.customMetrics : sample.metrics, maxX: row.maxX - 6, in: row, highlighted: false)
            }
        }
    }
}

// The popover in light and dark side by side, and its settings page.
for (name, settings, height) in [("themes.png", false, 560.0), ("settings.png", true, 390.0)] {
    let half: CGFloat = 420
    let size = NSSize(width: half * 2, height: height)
    canvas(size, name) {
        for (i, appearance) in [light, dark].enumerated() {
            appearance.performAsCurrentDrawingAppearance {
                let rect = NSRect(x: CGFloat(i) * half, y: 0, width: half, height: size.height)
                NSGraphicsContext.saveGraphicsState()
                rect.clip()
                wallpaper(rect, dark: i == 1)
                popover(typical.snapshot, appearance, top: 21, centerX: rect.midX, arrowX: nil, settings: settings)
                NSGraphicsContext.restoreGraphicsState()
            }
        }
    }
}
