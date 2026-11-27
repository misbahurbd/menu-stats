import AppKit

let historyLength = 60  // seconds of CPU and memory the popover charts

// The popover's content: one card per metric, drawn by hand so it stays light.
final class StatsView: NSView {
    struct Snapshot {
        var cpu = 0.0, cpuUser = 0.0, cpuSystem = 0.0, cpuReady = false, load = 0.0, cores = 0
        var cpuHistory: [Double] = []
        var ramUsed = 0.0, ramTotal = 0.0
        var ramHistory: [Double] = []
        var swapUsed = 0.0
        var pressure: Int32 = 0
        var diskFree = 0.0, diskTotal = 0.0
    }

    var snapshot = Snapshot() { didSet { needsDisplay = true } }
    var onExit: () -> Void = {}
    var onActivityMonitor: () -> Void = {}
    var onQuit: () -> Void = {}
    var onLoginToggle: (Bool) -> Void = { _ in }

    // "Open at login" works only once the app is in an Applications folder, so it isn't tied to a
    // disk image or a download folder.
    func setLogin(on: Bool, available: Bool) {
        loginBox.state = on ? .on : .off
        loginBox.isEnabled = available
        loginBox.toolTip = available ? nil : "Move MenuStats to your Applications folder first"
    }

    private lazy var loginBox = FirstClickButton(checkboxWithTitle: "Open at login", target: self, action: #selector(loginToggled))

    private let width: CGFloat = 300
    private let pad: CGFloat = 16
    private let chartH: CGFloat = 34
    private let barH: CGFloat = 6
    private let footerH: CGFloat = 14 + 1 + 10 + 20 + 10 + 24  // gap, divider, gap, checkbox, gap, buttons

    override var isFlipped: Bool { true }

    override var fittingSize: NSSize {
        // three headers, two charts, one bar, three captions, two dividers, footer
        NSSize(width: width, height: pad * 2 + 3 * (22 + 8 + 6 + 14) + 2 * chartH + barH + 2 * 25 + footerH)
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        setFrameSize(fittingSize)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                       owner: self, userInfo: nil))

        let monitor = footerButton("Activity Monitor", symbol: "waveform.path.ecg", action: #selector(activityMonitorTapped))
        let quit = footerButton("Quit", symbol: "power", action: #selector(quitTapped))
        let y = fittingSize.height - pad - 24
        monitor.frame = NSRect(x: pad, y: y, width: monitor.fittingSize.width + 6, height: 24)
        let qw = quit.fittingSize.width + 6
        quit.frame = NSRect(x: width - pad - qw, y: y, width: qw, height: 24)
        addSubview(monitor)
        addSubview(quit)

        loginBox.font = .systemFont(ofSize: 12)
        loginBox.frame = NSRect(x: pad, y: y - 10 - 20, width: width - pad * 2, height: 20)
        addSubview(loginBox)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    private func footerButton(_ title: String, symbol: String, action: Selector) -> NSButton {
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 11, weight: .medium))
        let b = FirstClickButton(title: title, image: image ?? NSImage(), target: self, action: action)
        b.bezelStyle = .rounded
        b.controlSize = .regular
        b.imagePosition = .imageLeading
        b.imageHugsTitle = true
        b.font = .systemFont(ofSize: 12, weight: .medium)
        return b
    }

    @objc private func activityMonitorTapped() { onActivityMonitor() }
    @objc private func quitTapped() { onQuit() }
    @objc private func loginToggled() { onLoginToggle(loginBox.state == .on) }

    override func mouseExited(with event: NSEvent) { onExit() }

    override func draw(_ dirtyRect: NSRect) {
        let s = snapshot
        var y = pad

        let ramPct = s.ramTotal > 0 ? s.ramUsed / s.ramTotal : 0
        let diskPct = s.diskTotal > 0 ? 1 - s.diskFree / s.diskTotal : 0

        // CPU
        header(&y, symbol: "cpu", title: "CPU", tint: .systemBlue, fraction: s.cpu,
               value: s.cpuReady ? String(format: "%.0f%%", s.cpu * 100) : "–")
        chart(&y, s.cpuHistory, tint: levelColor(s.cpu, normal: .systemBlue))
        caption(&y, String(format: "User %.0f%%  ·  System %.0f%%  ·  Load %.1f on %d cores",
                           s.cpuUser * 100, s.cpuSystem * 100, s.load, s.cores))
        divider(&y)

        // Memory
        header(&y, symbol: "memorychip", title: "Memory", tint: .systemPurple, fraction: ramPct,
               value: String(format: "%.1f GB", s.ramUsed))
        chart(&y, s.ramHistory, tint: levelColor(ramPct, normal: .systemPurple))
        let pressure: String
        switch s.pressure {
        case 4: pressure = "critical"
        case 2: pressure = "warning"
        case 1: pressure = "normal"
        default: pressure = "unknown"
        }
        caption(&y, String(format: "%.0f%% of %.0f GB  ·  Swap %.1f GB  ·  Pressure %@",
                           ramPct * 100, s.ramTotal, s.swapUsed, pressure),
                alert: s.pressure >= 2)
        divider(&y)

        // Disk
        header(&y, symbol: "internaldrive", title: "Disk", tint: .systemTeal, fraction: diskPct,
               value: String(format: "%.1f GB free", s.diskFree))
        bar(&y, diskPct, tint: levelColor(diskPct, normal: .systemTeal))
        caption(&y, String(format: "%.0f%% used of %.0f GB", diskPct * 100, s.diskTotal))
        divider(&y)  // above the footer buttons
    }

    // Icon chip, title, and the big value on the right.
    private func header(_ y: inout CGFloat, symbol: String, title: String, tint: NSColor, fraction: Double, value: String) {
        let chip = NSRect(x: pad, y: y, width: 22, height: 22)
        tint.withAlphaComponent(0.16).setFill()
        NSBezierPath(roundedRect: chip, xRadius: 6, yRadius: 6).fill()
        let config = NSImage.SymbolConfiguration(pointSize: 11, weight: .semibold)
            .applying(NSImage.SymbolConfiguration(paletteColors: [tint]))
        if let icon = NSImage(systemSymbolName: symbol, accessibilityDescription: title)?.withSymbolConfiguration(config) {
            let r = NSRect(x: chip.midX - icon.size.width / 2, y: chip.midY - icon.size.height / 2,
                           width: icon.size.width, height: icon.size.height)
            icon.draw(in: r, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        }
        let titleAttrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 13, weight: .semibold),
                                                         .foregroundColor: NSColor.labelColor]
        let ts = (title as NSString).size(withAttributes: titleAttrs)
        (title as NSString).draw(at: NSPoint(x: chip.maxX + 8, y: chip.midY - ts.height / 2), withAttributes: titleAttrs)

        let valueAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 15, weight: .semibold),
            .foregroundColor: levelColor(fraction, normal: .labelColor),
        ]
        let vs = (value as NSString).size(withAttributes: valueAttrs)
        (value as NSString).draw(at: NSPoint(x: width - pad - vs.width, y: chip.midY - vs.height / 2), withAttributes: valueAttrs)
        y += 22 + 8
    }

    // Area chart of the last minute, newest on the right, on a fixed 0–100% scale.
    private func chart(_ y: inout CGFloat, _ values: [Double], tint: NSColor) {
        let rect = NSRect(x: pad, y: y, width: width - pad * 2, height: chartH)
        let clip = NSBezierPath(roundedRect: rect, xRadius: 6, yRadius: 6)
        NSColor.labelColor.withAlphaComponent(0.05).setFill()
        clip.fill()

        NSGraphicsContext.saveGraphicsState()
        clip.addClip()
        let grid = NSBezierPath()
        grid.move(to: NSPoint(x: rect.minX, y: rect.midY))
        grid.line(to: NSPoint(x: rect.maxX, y: rect.midY))
        grid.setLineDash([2, 3], count: 2, phase: 0)
        grid.lineWidth = 0.5
        NSColor.labelColor.withAlphaComponent(0.12).setStroke()
        grid.stroke()

        if values.count > 1 {
            let step = (rect.width - 4) / CGFloat(historyLength - 1)
            let startX = rect.maxX - 4 - step * CGFloat(values.count - 1)  // room for the "now" dot
            let points = values.enumerated().map { i, v in
                NSPoint(x: startX + step * CGFloat(i), y: rect.maxY - 2 - (rect.height - 4) * CGFloat(min(max(v, 0), 1)))
            }
            let line = NSBezierPath()
            line.move(to: points[0])
            points.dropFirst().forEach { line.line(to: $0) }

            let area = line.copy() as! NSBezierPath
            area.line(to: NSPoint(x: rect.maxX, y: points.last!.y))  // shade under the "now" dot too
            area.line(to: NSPoint(x: rect.maxX, y: rect.maxY))
            area.line(to: NSPoint(x: points[0].x, y: rect.maxY))
            area.close()
            NSGradient(starting: tint.withAlphaComponent(0.35), ending: tint.withAlphaComponent(0.03))?.draw(in: area, angle: 90)

            line.lineWidth = 1.5
            line.lineJoinStyle = .round
            tint.setStroke()
            line.stroke()

            let last = points.last!
            tint.setFill()
            NSBezierPath(ovalIn: NSRect(x: last.x - 3, y: last.y - 3, width: 6, height: 6)).fill()
        }
        NSGraphicsContext.restoreGraphicsState()
        y += chartH + 6
    }

    private func bar(_ y: inout CGFloat, _ fraction: Double, tint: NSColor) {
        let track = NSRect(x: pad, y: y, width: width - pad * 2, height: barH)
        NSColor.labelColor.withAlphaComponent(0.08).setFill()
        NSBezierPath(roundedRect: track, xRadius: barH / 2, yRadius: barH / 2).fill()
        let f = CGFloat(min(max(fraction, 0), 1))
        if f > 0 {
            tint.setFill()
            NSBezierPath(roundedRect: NSRect(x: track.minX, y: track.minY, width: max(barH, track.width * f), height: barH),
                         xRadius: barH / 2, yRadius: barH / 2).fill()
        }
        y += barH + 6
    }

    private func caption(_ y: inout CGFloat, _ text: String, alert: Bool = false) {
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular),
            .foregroundColor: alert ? NSColor.systemOrange : NSColor.secondaryLabelColor,
        ]
        (text as NSString).draw(at: NSPoint(x: pad, y: y), withAttributes: attrs)
        y += 14
    }

    private func divider(_ y: inout CGFloat) {
        y += 12
        NSColor.separatorColor.setFill()
        NSRect(x: pad, y: y, width: width - pad * 2, height: 1).fill()
        y += 13
    }
}

// The popover's window is never key (the app stays in the background), so take the first click.
final class FirstClickButton: NSButton {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
