import AppKit

// The panel's content, drawn by hand so it stays light. Each section is a rounded card built from the
// same parts:
//   header   symbol, title, a bar for how full it is (in one column across sections), and on the right
//            the share in use ("42% used") in its level color
//   chart    activity over the last two minutes, for CPU and network
//   cells    rows of up to three "label  value" pairs; capacities always read Used, Available, Total
// The accent color marks normal values; orange and red appear only at a warning or critical level.
// The gear in the footer swaps the sections for the settings page.
final class StatsView: NSView {
    struct Snapshot {
        var cpuUser = 0.0, cpuSystem = 0.0, cpuReady = false
        var cores: [Double] = []  // busy share per core; empty until the second reading
        var coreCount = 0
        var load = 0.0
        var thermal = ProcessInfo.ThermalState.nominal
        var uptime: TimeInterval = 0
        var cpuHistory = History()

        var memUsed = 0.0, memTotal = 0.0, swap = 0.0  // bytes
        var pressure: Int32 = 0

        var diskUsed = 0.0, diskTotal = 0.0  // bytes
        var diskRead: Double?, diskWrite: Double?  // bytes per second

        var netDown: Double?, netUp: Double?
        var netHistory = History()

        var battery: Battery?
    }

    static let width: CGFloat = 352
    static let cornerRadius: CGFloat = 14

    var snapshot = Snapshot() { didSet { if !showingSettings { needsDisplay = true } } }
    var preferences = Preferences() {
        didSet {
            settings?.preferences = preferences
            if preferences.sections != oldValue.sections { relayout() }
        }
    }
    // Laptops get a battery section; set once before the popover first opens.
    var showsBattery = false { didSet { relayout() } }
    var onExit: () -> Void = {}
    var onActivityMonitor: () -> Void = {}
    var onQuit: () -> Void = {}
    var onLoginToggle: (Bool) -> Void = { _ in }
    var onPreferencesChanged: (Preferences) -> Void = { _ in }
    var onSettingsShown: () -> Void = {}
    var onResize: () -> Void = {}

    private(set) var showingSettings = false

    // The settings page is built when opened and released when left: its controls would otherwise
    // hold a few megabytes all day for a page that is rarely open.
    func showSettings() {
        guard !showingSettings else { return }
        let page = SettingsView()
        page.showsBattery = showsBattery
        page.preferences = preferences
        page.setLogin(on: login.on, available: login.available)
        page.onChange = { [weak self] p in
            guard let self else { return }
            self.preferences = p
            self.onPreferencesChanged(p)
        }
        page.onLoginToggle = { [weak self] on in self?.onLoginToggle(on) }
        addSubview(page)
        settings = page
        showingSettings = true
        relayout()
        onSettingsShown()
    }

    func showStats() {
        guard showingSettings else { return }
        settings?.removeFromSuperview()
        settings = nil
        showingSettings = false
        relayout()
    }

    // "Open at login" works only once the app is in an Applications folder, so it isn't tied to a
    // disk image or a download folder.
    func setLogin(on: Bool, available: Bool) {
        login = (on, available)
        settings?.setLogin(on: on, available: available)
    }

    private var settings: SettingsView?
    private var login = (on: false, available: false)
    private lazy var settingsButton = footerButton("", action: #selector(settingsTapped))
    private lazy var monitorButton = footerButton("Activity Monitor", action: #selector(activityMonitorTapped))
    private lazy var quitButton = footerButton("Quit", action: #selector(quitTapped))

    private let width = StatsView.width
    private let pad: CGFloat = 18  // content inset: card margin + card padding
    private let margin: CGFloat = 8  // cards and footer from the panel's edge
    private let cardPad: CGFloat = 10
    private var inner: CGFloat { width - pad * 2 }
    private let top: CGFloat = 8
    private let chartH: CGFloat = 30
    private let barH: CGFloat = 6
    private let footerH: CGFloat = 24 + 10  // buttons, bottom margin
    private var contentH: CGFloat = 0  // everything above the footer
    private var measuring = false  // when set, the drawing helpers only advance y

    override var isFlipped: Bool { true }
    override var fittingSize: NSSize { NSSize(width: width, height: contentH + footerH) }

    override init(frame: NSRect) {
        super.init(frame: frame)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                       owner: self, userInfo: nil))
        [settingsButton, monitorButton, quitButton].forEach(addSubview)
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
        if let settings {
            contentH = settings.height
            settings.frame.origin = .zero
        } else {
            measuring = true
            contentH = drawContent()
            measuring = false
        }
        setFrameSize(fittingSize)

        // Footer: settings on the left, Activity Monitor and Quit on the right.
        let y = contentH
        if showingSettings {
            settingsButton.image = nil
            settingsButton.title = "Done"
        } else {
            settingsButton.title = ""
            settingsButton.image = NSImage(systemSymbolName: "gearshape", accessibilityDescription: "Settings")
        }
        settingsButton.toolTip = showingSettings ? nil : "Settings"
        let sw = max(32, settingsButton.fittingSize.width)
        settingsButton.frame = NSRect(x: pad, y: y, width: sw, height: 24)
        let qw = quitButton.fittingSize.width, mw = monitorButton.fittingSize.width
        quitButton.frame = NSRect(x: width - pad - qw, y: y, width: qw, height: 24)
        monitorButton.frame = NSRect(x: quitButton.frame.minX - 8 - mw, y: y, width: mw, height: 24)
        needsDisplay = true
        onResize()
    }

    @objc private func settingsTapped() { showingSettings ? showStats() : showSettings() }
    @objc private func activityMonitorTapped() { onActivityMonitor() }
    @objc private func quitTapped() { onQuit() }

    override func mouseExited(with event: NSEvent) { onExit() }

    override func draw(_ dirtyRect: NSRect) {
        // The menu material alone lets a bright window behind wash out the text, so a wash of the window
        // color goes over it; a hairline edge separates the panel from what's behind, as system panels do.
        NSColor.windowBackgroundColor.withAlphaComponent(0.6).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: Self.cornerRadius, yRadius: Self.cornerRadius).fill()
        let edge = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: Self.cornerRadius - 0.5,
                                yRadius: Self.cornerRadius - 0.5)
        edge.lineWidth = 1
        NSColor.labelColor.withAlphaComponent(0.12).setStroke()
        edge.stroke()
        if !showingSettings { _ = drawContent() }
    }

    // MARK: Sections

    // Draws every visible section top to bottom and returns where the footer starts.
    private func drawContent() -> CGFloat {
        let s = snapshot
        let shown = preferences.sections
        var y = top

        if shown.contains(.cpu) {
            card(&y) { y in
                let cpu = s.cpuUser + s.cpuSystem
                header(&y, symbol: "cpu", title: "CPU", value: s.cpuReady ? Format.percent(cpu) : "–", suffix: "used",
                       level: s.cpuReady ? .cpu(cpu) : .normal)
                chart(&y, s.cpuHistory)
                if shown.contains(.cores) { coreStrip(&y, s.cores, count: s.coreCount) }
                cells(&y, [Cell("User", s.cpuReady ? Format.percent(s.cpuUser) : "–"),
                           Cell("System", s.cpuReady ? Format.percent(s.cpuSystem) : "–"),
                           Cell("Load", String(format: "%.2f", s.load))])
                cells(&y, [Cell("Thermal", Format.thermal(s.thermal), level: .thermal(s.thermal)),
                           Cell("Uptime", Format.duration(minutes: Int(s.uptime / 60))),
                           Cell("Cores", "\(s.coreCount)")])
            }
        }

        if shown.contains(.memory) {
            card(&y) { y in
                // Colored by memory pressure, not by how full it is.
                let mem = s.memTotal > 0 ? s.memUsed / s.memTotal : 0
                let level = Level.memory(pressure: s.pressure)
                header(&y, symbol: "memorychip", title: "Memory", value: Format.percent(mem), suffix: "used", level: level, bar: mem)
                cells(&y, [Cell("Used", Format.bytes(s.memUsed, binary: true)),
                           Cell("Available", Format.bytes(s.memTotal - s.memUsed, binary: true)),
                           Cell("Total", Format.bytes(s.memTotal, binary: true))])
                cells(&y, [Cell("Pressure", Format.pressure(s.pressure), level: level),
                           Cell("Swap", Format.bytes(s.swap, binary: true))])
            }
        }

        if shown.contains(.disk) {
            card(&y) { y in
                // The startup disk, available as Finder counts it.
                let disk = s.diskTotal > 0 ? s.diskUsed / s.diskTotal : 0
                header(&y, symbol: "internaldrive", title: "Disk", value: s.diskTotal > 0 ? Format.percent(disk) : "–", suffix: "used",
                       level: .disk(disk), bar: disk)
                cells(&y, [Cell("Used", Format.bytes(s.diskUsed)),
                           Cell("Available", Format.bytes(s.diskTotal - s.diskUsed)),
                           Cell("Total", Format.bytes(s.diskTotal))])
                cells(&y, [Cell("Read", Format.rate(s.diskRead)), Cell("Write", Format.rate(s.diskWrite))])
            }
        }

        if shown.contains(.network) {
            card(&y) { y in
                // Download above the line, upload below, on one scale.
                let peak = s.netHistory.peak
                header(&y, symbol: "network", title: "Network", value: nil, suffix: nil, level: .normal)
                mirrorChart(&y, s.netHistory, scale: max(peak, 100_000))
                cells(&y, [Cell("↓ Down", Format.rate(s.netDown)), Cell("↑ Up", Format.rate(s.netUp)),
                           Cell("Peak", Format.rate(s.netHistory.points.isEmpty ? nil : peak))])
            }
        }

        if showsBattery && shown.contains(.battery) {
            card(&y) { y in
                let b = s.battery
                let level = b.map { Level.battery($0.charge, charging: $0.charging) } ?? .normal
                header(&y, symbol: batterySymbol(b), title: "Battery", value: b.map { Format.percent($0.charge) } ?? "–",
                       suffix: nil, level: level, bar: b?.charge ?? 0)
                cells(&y, [Cell("Status", b?.summary ?? "–", span: 2), Cell("Cycles", b?.cycles.map { "\($0)" } ?? "–")])
            }
        }

        return y + 2
    }

    // One section on a soft rounded card. The body is measured first, so the card is drawn under it.
    private func card(_ y: inout CGFloat, _ body: (inout CGFloat) -> Void) {
        let start = y
        var end = y + cardPad
        let wasMeasuring = measuring
        measuring = true
        body(&end)
        measuring = wasMeasuring
        let rect = NSRect(x: margin, y: start, width: width - margin * 2, height: end - start + cardPad - 4)
        if !measuring {
            NSColor.labelColor.withAlphaComponent(0.05).setFill()
            NSBezierPath(roundedRect: rect, xRadius: 10, yRadius: 10).fill()
            var inner = start + cardPad
            body(&inner)
        }
        y = rect.maxY + 6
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
        .font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.secondaryLabelColor]
    private static let cellValueFont = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .semibold)
    private static let axisAttrs: [NSAttributedString.Key: Any] = [
        .font: NSFont.systemFont(ofSize: 9, weight: .medium), .foregroundColor: NSColor.tertiaryLabelColor]

    // Header bars start and end at the same x in every section: after the widest title, before the widest value.
    private static let titleColumn: CGFloat = ["CPU", "Memory", "Disk", "Network", "Battery"]
        .map { ($0 as NSString).size(withAttributes: titleAttrs).width }.max() ?? 60
    private static let valueColumn: CGFloat = {
        let s = NSMutableAttributedString(string: "100%", attributes: [.font: headerValueFont])
        s.append(NSAttributedString(string: " used", attributes: suffixAttrs))
        return s.size().width
    }()

    private var symbols: [String: NSImage] = [:]

    private func symbol(_ name: String) -> NSImage? {
        if let image = symbols[name] { return image }
        let config = NSImage.SymbolConfiguration(pointSize: 12, weight: .regular)
            .applying(NSImage.SymbolConfiguration(paletteColors: [.secondaryLabelColor]))
        let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(config)
        symbols[name] = image
        return image
    }

    private func header(_ y: inout CGFloat, symbol name: String, title: String, value: String?, suffix: String?,
                        level: Level, bar: Double? = nil) {
        let mid = y + 9
        y += 18 + (bar == nil ? 8 : 7)
        guard !measuring else { return }
        if let icon = symbol(name) {
            let s = icon.size
            icon.draw(in: NSRect(x: pad + (16 - s.width) / 2, y: mid - s.height / 2, width: s.width, height: s.height),
                      from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        }
        let ts = (title as NSString).size(withAttributes: Self.titleAttrs)
        (title as NSString).draw(at: NSPoint(x: pad + 22, y: mid - ts.height / 2), withAttributes: Self.titleAttrs)

        if let bar {
            let x0 = pad + 22 + Self.titleColumn + 14, x1 = width - pad - Self.valueColumn - 14
            let track = NSRect(x: x0, y: mid - barH / 2, width: x1 - x0, height: barH)
            NSColor.labelColor.withAlphaComponent(0.1).setFill()
            NSBezierPath(roundedRect: track, xRadius: barH / 2, yRadius: barH / 2).fill()
            let f = CGFloat(min(max(bar, 0), 1))
            if f > 0 {
                level.color(.controlAccentColor).setFill()
                NSBezierPath(roundedRect: NSRect(x: x0, y: track.minY, width: max(barH, track.width * f), height: barH),
                             xRadius: barH / 2, yRadius: barH / 2).fill()
            }
        }

        guard let value else { return }
        let text = NSMutableAttributedString(string: value, attributes: [
            .font: Self.headerValueFont, .foregroundColor: level.color(.labelColor)])
        if let suffix { text.append(NSAttributedString(string: " " + suffix, attributes: Self.suffixAttrs)) }
        let size = text.size()
        text.draw(at: NSPoint(x: width - pad - size.width, y: mid - size.height / 2))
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
        y += chartH + 6
        guard !measuring else { return }
        chartBackground(rect)
        gridline(rect.midY, in: rect)
        let amp = rect.height / 2 - 2
        plot(history.points, { $0.a }, in: rect, base: rect.midY, amplitude: amp, scale: scale)
        plot(history.points, { $0.b }, in: rect, base: rect.midY, amplitude: -amp, scale: scale)
        ("↓" as NSString).draw(at: NSPoint(x: rect.minX + 4, y: rect.minY), withAttributes: Self.axisAttrs)
        ("↑" as NSString).draw(at: NSPoint(x: rect.minX + 4, y: rect.maxY - 12), withAttributes: Self.axisAttrs)
        NSGraphicsContext.restoreGraphicsState()
    }

    // Fills the chart's rounded background and clips to it; the caller restores the graphics state.
    private func chartBackground(_ rect: NSRect) {
        let path = NSBezierPath(roundedRect: rect, xRadius: 5, yRadius: 5)
        NSColor.labelColor.withAlphaComponent(0.035).setFill()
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
        let h: CGFloat = 8
        let rowY = y
        y += h + 8
        guard !measuring, count > 0 else { return }
        let gap: CGFloat = count > 24 ? 1 : 2
        let w = (inner - gap * CGFloat(count - 1)) / CGFloat(count)
        for i in 0..<count {
            let r = NSRect(x: pad + CGFloat(i) * (w + gap), y: rowY, width: w, height: h)
            NSColor.labelColor.withAlphaComponent(0.1).setFill()
            NSBezierPath(roundedRect: r, xRadius: 1.5, yRadius: 1.5).fill()
            guard i < cores.count, cores[i] > 0.005 else { continue }
            let fh = max(2, (h * CGFloat(min(cores[i], 1))).rounded())
            NSColor.controlAccentColor.setFill()
            NSBezierPath(roundedRect: NSRect(x: r.minX, y: r.maxY - fh, width: w, height: fh), xRadius: 1.5, yRadius: 1.5).fill()
        }
    }

    private struct Cell {
        let label: String, value: String, level: Level, span: Int
        init(_ label: String, _ value: String, level: Level = .normal, span: Int = 1) {
            self.label = label
            self.value = value
            self.level = level
            self.span = span
        }
    }

    // Up to three "label value" pairs on one line, each starting at a fixed column so rows line up.
    private func cells(_ y: inout CGFloat, _ items: [Cell]) {
        let rowY = y
        y += 15 + 4
        guard !measuring else { return }
        let column = inner / 3
        var c = 0
        for item in items {
            let x = pad + CGFloat(c) * column
            (item.label as NSString).draw(at: NSPoint(x: x, y: rowY), withAttributes: Self.cellLabelAttrs)
            let labelEnd = x + (item.label as NSString).size(withAttributes: Self.cellLabelAttrs).width
            let attrs: [NSAttributedString.Key: Any] = [.font: Self.cellValueFont, .foregroundColor: item.level.color(.labelColor)]
            (item.value as NSString).draw(at: NSPoint(x: labelEnd + 5, y: rowY), withAttributes: attrs)
            c += item.span
        }
    }
}

// The panel is never key (the app stays in the background), so take the first click.
final class FirstClickButton: NSButton {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
