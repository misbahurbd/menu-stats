import AppKit

// The popover's content, drawn by hand so it stays light. Every section is built from the same parts:
//   header   symbol, title, and on the right the share in use ("42% used") in its level color
//   visual   a bar for how full something is, a chart for activity over the last two minutes
//   cells    rows of up to three label-over-value pairs; capacities always read Used, Available, Total
// The accent color marks normal values; orange and red appear only at a warning or critical level.
final class StatsView: NSView {
    struct Snapshot {
        var cpuUser = 0.0, cpuSystem = 0.0, cpuReady = false
        var cores: [Double] = []  // busy share per core; empty until the second reading
        var coreCount = 0
        var load = 0.0
        var thermal = ProcessInfo.ThermalState.nominal
        var uptime: TimeInterval = 0
        var cpuHistory = History()

        var memUsed = 0.0, memTotal = 0.0, swap = 0.0, compressed = 0.0  // bytes
        var pressure: Int32 = 0

        var diskUsed = 0.0, diskTotal = 0.0  // bytes
        var diskRead: Double?, diskWrite: Double?  // bytes per second

        var netDown: Double?, netUp: Double?
        var netHistory = History()

        var battery: Battery?
    }

    var snapshot = Snapshot() { didSet { needsDisplay = true } }
    // Laptops get a battery section; set once before the popover first opens.
    var showsBattery = false { didSet { if showsBattery != oldValue { relayout() } } }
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
    private lazy var monitorButton = footerButton("Activity Monitor", action: #selector(activityMonitorTapped))
    private lazy var quitButton = footerButton("Quit", action: #selector(quitTapped))

    private let width: CGFloat = 320
    private let pad: CGFloat = 16
    private var inner: CGFloat { width - pad * 2 }
    private let top: CGFloat = 14
    private let chartH: CGFloat = 34
    private let barH: CGFloat = 6
    private let footerH: CGFloat = 24 + 12  // buttons, bottom margin
    private var contentH: CGFloat = 0  // everything above the footer
    private var measuring = false  // when set, the drawing helpers only advance y

    override var isFlipped: Bool { true }
    override var fittingSize: NSSize { NSSize(width: width, height: contentH + footerH) }

    override init(frame: NSRect) {
        super.init(frame: frame)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                       owner: self, userInfo: nil))
        loginBox.font = .systemFont(ofSize: 12)
        [loginBox, monitorButton, quitButton].forEach(addSubview)
        relayout()
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    private func footerButton(_ title: String, action: Selector) -> NSButton {
        let b = FirstClickButton(title: title, target: self, action: action)
        b.bezelStyle = .rounded
        b.font = .systemFont(ofSize: 12)
        return b
    }

    private func relayout() {
        measuring = true
        contentH = drawContent()
        measuring = false
        setFrameSize(fittingSize)
        // Footer: "Open at login" on the left, the two buttons on the right, on one line.
        let y = contentH
        let qw = quitButton.fittingSize.width, mw = monitorButton.fittingSize.width
        quitButton.frame = NSRect(x: width - pad - qw, y: y, width: qw, height: 24)
        monitorButton.frame = NSRect(x: quitButton.frame.minX - 8 - mw, y: y, width: mw, height: 24)
        loginBox.frame = NSRect(x: pad, y: y + 2, width: monitorButton.frame.minX - pad - 4, height: 20)
        needsDisplay = true
    }

    @objc private func activityMonitorTapped() { onActivityMonitor() }
    @objc private func quitTapped() { onQuit() }
    @objc private func loginToggled() { onLoginToggle(loginBox.state == .on) }

    override func mouseExited(with event: NSEvent) { onExit() }

    override func draw(_ dirtyRect: NSRect) { _ = drawContent() }

    // MARK: Sections

    // Draws every section top to bottom and returns where the footer starts.
    private func drawContent() -> CGFloat {
        let s = snapshot
        var y = top

        // CPU: busy share over the last two minutes, then per core, then the split and system state.
        let cpu = s.cpuUser + s.cpuSystem
        header(&y, symbol: "cpu", title: "CPU", value: s.cpuReady ? Format.percent(cpu) : "–", suffix: "used",
               level: s.cpuReady ? .cpu(cpu) : .normal)
        chart(&y, s.cpuHistory)
        coreStrip(&y, s.cores, count: s.coreCount)
        cells(&y, [Cell("User", s.cpuReady ? Format.percent(s.cpuUser) : "–"),
                   Cell("System", s.cpuReady ? Format.percent(s.cpuSystem) : "–"),
                   Cell("Load average", String(format: "%.2f", s.load))])
        cells(&y, [Cell("Cores", "\(s.coreCount)"),
                   Cell("Thermal", Format.thermal(s.thermal), level: .thermal(s.thermal)),
                   Cell("Uptime", Format.duration(minutes: Int(s.uptime / 60)))])
        divider(&y)

        // Memory: colored by memory pressure, not by how full it is.
        let mem = s.memTotal > 0 ? s.memUsed / s.memTotal : 0
        let memLevel = Level.memory(pressure: s.pressure)
        header(&y, symbol: "memorychip", title: "Memory", value: Format.percent(mem), suffix: "used", level: memLevel)
        bar(&y, mem, level: memLevel)
        cells(&y, [Cell("Used", Format.bytes(s.memUsed, binary: true)),
                   Cell("Available", Format.bytes(s.memTotal - s.memUsed, binary: true)),
                   Cell("Total", Format.bytes(s.memTotal, binary: true))])
        cells(&y, [Cell("Pressure", Format.pressure(s.pressure), level: memLevel),
                   Cell("Swap", Format.bytes(s.swap, binary: true)),
                   Cell("Compressed", Format.bytes(s.compressed, binary: true))])
        divider(&y)

        // Disk: the startup disk, available as Finder counts it.
        let disk = s.diskTotal > 0 ? s.diskUsed / s.diskTotal : 0
        header(&y, symbol: "internaldrive", title: "Disk", value: s.diskTotal > 0 ? Format.percent(disk) : "–", suffix: "used",
               level: .disk(disk))
        bar(&y, disk, level: .disk(disk))
        cells(&y, [Cell("Used", Format.bytes(s.diskUsed)),
                   Cell("Available", Format.bytes(s.diskTotal - s.diskUsed)),
                   Cell("Total", Format.bytes(s.diskTotal))])
        cells(&y, [Cell("Read", Format.rate(s.diskRead)), Cell("Write", Format.rate(s.diskWrite))])
        divider(&y)

        // Network: download above the line, upload below, on one scale.
        let peak = s.netHistory.peak
        header(&y, symbol: "network", title: "Network", value: nil, suffix: nil, level: .normal)
        mirrorChart(&y, s.netHistory, scale: max(peak, 100_000))
        cells(&y, [Cell("↓ Download", Format.rate(s.netDown)),
                   Cell("↑ Upload", Format.rate(s.netUp)),
                   Cell("Peak", Format.rate(s.netHistory.points.isEmpty ? nil : peak))])

        if showsBattery {
            divider(&y)
            let b = s.battery
            let level = b.map { Level.battery($0.charge, charging: $0.charging) } ?? .normal
            header(&y, symbol: batterySymbol(b), title: "Battery", value: b.map { Format.percent($0.charge) } ?? "–", suffix: nil,
                   level: level)
            bar(&y, b?.charge ?? 0, level: level)
            cells(&y, [Cell("Status", b?.status ?? "–"),
                       Cell(b?.charging == true ? "Until full" : "Remaining", b?.minutes.map { Format.duration(minutes: $0) } ?? "–"),
                       Cell("Cycles", b?.cycles.map { "\($0)" } ?? "–")])
        }
        divider(&y)
        return y
    }

    private func batterySymbol(_ b: Battery?) -> String {
        guard let b else { return "battery.100" }
        if b.charging { return "battery.100.bolt" }
        switch b.charge {
        case 0.88...: return "battery.100"
        case 0.63...: return "battery.75"
        case 0.38...: return "battery.50"
        case 0.13...: return "battery.25"
        default: return "battery.0"
        }
    }

    // MARK: Parts

    private static let titleAttrs: [NSAttributedString.Key: Any] = [
        .font: NSFont.systemFont(ofSize: 13, weight: .semibold), .foregroundColor: NSColor.labelColor]
    private static let headerValueFont = NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .semibold)
    private static let suffixAttrs: [NSAttributedString.Key: Any] = [
        .font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.secondaryLabelColor]
    private static let cellLabelAttrs: [NSAttributedString.Key: Any] = [
        .font: NSFont.systemFont(ofSize: 10.5), .foregroundColor: NSColor.secondaryLabelColor]
    private static let cellValueFont = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)
    private static let axisAttrs: [NSAttributedString.Key: Any] = [
        .font: NSFont.systemFont(ofSize: 9, weight: .medium), .foregroundColor: NSColor.tertiaryLabelColor]

    private var symbols: [String: NSImage] = [:]

    private func symbol(_ name: String) -> NSImage? {
        if let image = symbols[name] { return image }
        let config = NSImage.SymbolConfiguration(pointSize: 12, weight: .regular)
            .applying(NSImage.SymbolConfiguration(paletteColors: [.secondaryLabelColor]))
        let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(config)
        symbols[name] = image
        return image
    }

    private func header(_ y: inout CGFloat, symbol name: String, title: String, value: String?, suffix: String?, level: Level) {
        let mid = y + 9
        y += 18 + 8
        guard !measuring else { return }
        if let icon = symbol(name) {
            let s = icon.size
            icon.draw(in: NSRect(x: pad + (16 - s.width) / 2, y: mid - s.height / 2, width: s.width, height: s.height),
                      from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        }
        let ts = (title as NSString).size(withAttributes: Self.titleAttrs)
        (title as NSString).draw(at: NSPoint(x: pad + 22, y: mid - ts.height / 2), withAttributes: Self.titleAttrs)

        guard let value else { return }
        let text = NSMutableAttributedString(string: value, attributes: [
            .font: Self.headerValueFont, .foregroundColor: level.color(.labelColor)])
        if let suffix { text.append(NSAttributedString(string: " " + suffix, attributes: Self.suffixAttrs)) }
        let size = text.size()
        text.draw(at: NSPoint(x: width - pad - size.width, y: mid - size.height / 2))
    }

    private func bar(_ y: inout CGFloat, _ fraction: Double, level: Level) {
        let track = NSRect(x: pad, y: y, width: inner, height: barH)
        y += barH + 10
        guard !measuring else { return }
        NSColor.labelColor.withAlphaComponent(0.1).setFill()
        NSBezierPath(roundedRect: track, xRadius: barH / 2, yRadius: barH / 2).fill()
        let f = CGFloat(min(max(fraction, 0), 1))
        guard f > 0 else { return }
        level.color(.controlAccentColor).setFill()
        NSBezierPath(roundedRect: NSRect(x: track.minX, y: track.minY, width: max(barH, track.width * f), height: barH),
                     xRadius: barH / 2, yRadius: barH / 2).fill()
    }

    // Share of all cores over the last two minutes, newest on the right, on a fixed 0–100% scale.
    private func chart(_ y: inout CGFloat, _ history: History) {
        let rect = NSRect(x: pad, y: y, width: inner, height: chartH)
        y += chartH + 6
        guard !measuring else { return }
        chartBackground(rect)
        gridline(rect.midY, in: rect)
        plot(history.points, { $0.a }, in: rect, base: rect.maxY, amplitude: rect.height - 3, scale: 1)
        NSGraphicsContext.restoreGraphicsState()
    }

    // Download (a) rises from the middle line, upload (b) hangs below it.
    private func mirrorChart(_ y: inout CGFloat, _ history: History, scale: Double) {
        let rect = NSRect(x: pad, y: y, width: inner, height: chartH)
        y += chartH + 8
        guard !measuring else { return }
        chartBackground(rect)
        gridline(rect.midY, in: rect)
        let amp = rect.height / 2 - 2
        plot(history.points, { $0.a }, in: rect, base: rect.midY, amplitude: amp, scale: scale)
        plot(history.points, { $0.b }, in: rect, base: rect.midY, amplitude: -amp, scale: scale)
        ("↓" as NSString).draw(at: NSPoint(x: rect.minX + 4, y: rect.minY + 1), withAttributes: Self.axisAttrs)
        ("↑" as NSString).draw(at: NSPoint(x: rect.minX + 4, y: rect.maxY - 12), withAttributes: Self.axisAttrs)
        NSGraphicsContext.restoreGraphicsState()
    }

    // Fills the chart's rounded background and clips to it; the caller restores the graphics state.
    private func chartBackground(_ rect: NSRect) {
        let path = NSBezierPath(roundedRect: rect, xRadius: 5, yRadius: 5)
        NSColor.labelColor.withAlphaComponent(0.04).setFill()
        path.fill()
        NSGraphicsContext.saveGraphicsState()
        path.addClip()
    }

    private func gridline(_ y: CGFloat, in rect: NSRect) {
        let grid = NSBezierPath()
        grid.move(to: NSPoint(x: rect.minX, y: y))
        grid.line(to: NSPoint(x: rect.maxX, y: y))
        grid.setLineDash([2, 3], count: 2, phase: 0)
        grid.lineWidth = 0.5
        NSColor.labelColor.withAlphaComponent(0.12).setStroke()
        grid.stroke()
    }

    // One series as a line with a light fill to its base, placed on the time axis by each sample's time.
    private func plot(_ points: [History.Point], _ value: (History.Point) -> Double, in rect: NSRect,
                      base: CGFloat, amplitude: CGFloat, scale: Double) {
        guard points.count > 1, let now = points.last?.t, scale > 0 else { return }
        let line = NSBezierPath()
        var firstX = rect.maxX
        for (i, p) in points.enumerated() {
            let x = rect.maxX - CGFloat((now - p.t) / historyWindow) * rect.width
            let pt = NSPoint(x: x, y: base - amplitude * CGFloat(min(max(value(p) / scale, 0), 1)))
            if i == 0 {
                line.move(to: pt)
                firstX = x
            } else {
                line.line(to: pt)
            }
        }
        let tint = NSColor.controlAccentColor
        let area = line.copy() as! NSBezierPath
        area.line(to: NSPoint(x: rect.maxX, y: base))
        area.line(to: NSPoint(x: firstX, y: base))
        area.close()
        tint.withAlphaComponent(0.2).setFill()
        area.fill()
        line.lineWidth = 1.25
        line.lineJoinStyle = .round
        tint.setStroke()
        line.stroke()
    }

    // One small gauge per core, filled from the bottom, so a single busy core stands out.
    private func coreStrip(_ y: inout CGFloat, _ cores: [Double], count: Int) {
        let h: CGFloat = 12
        let rowY = y
        y += h + 10
        guard !measuring, count > 0 else { return }
        let gap: CGFloat = count > 24 ? 1 : 2
        let w = (inner - gap * CGFloat(count - 1)) / CGFloat(count)
        for i in 0..<count {
            let r = NSRect(x: pad + CGFloat(i) * (w + gap), y: rowY, width: w, height: h)
            NSColor.labelColor.withAlphaComponent(0.1).setFill()
            NSBezierPath(roundedRect: r, xRadius: 2, yRadius: 2).fill()
            guard i < cores.count, cores[i] > 0.005 else { continue }
            let fh = max(2, (h * CGFloat(min(cores[i], 1))).rounded())
            NSColor.controlAccentColor.setFill()
            NSBezierPath(roundedRect: NSRect(x: r.minX, y: r.maxY - fh, width: w, height: fh), xRadius: 2, yRadius: 2).fill()
        }
    }

    private struct Cell {
        let label: String, value: String, level: Level
        init(_ label: String, _ value: String, level: Level = .normal) {
            self.label = label
            self.value = value
            self.level = level
        }
    }

    // Up to three label-over-value pairs in fixed columns, so values line up from section to section.
    private func cells(_ y: inout CGFloat, _ items: [Cell]) {
        let rowY = y
        y += 13 + 15 + 6
        guard !measuring else { return }
        let column = inner / 3
        for (i, c) in items.enumerated() {
            let x = pad + CGFloat(i) * column
            (c.label as NSString).draw(at: NSPoint(x: x, y: rowY), withAttributes: Self.cellLabelAttrs)
            let attrs: [NSAttributedString.Key: Any] = [.font: Self.cellValueFont, .foregroundColor: c.level.color(.labelColor)]
            (c.value as NSString).draw(at: NSPoint(x: x, y: rowY + 13), withAttributes: attrs)
        }
    }

    private func divider(_ y: inout CGFloat) {
        y += 4
        if !measuring {
            NSColor.separatorColor.setFill()
            NSRect(x: pad, y: y, width: inner, height: 1).fill()
        }
        y += 1 + 12
    }
}

// The popover's window is never key (the app stays in the background), so take the first click.
final class FirstClickButton: NSButton {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
