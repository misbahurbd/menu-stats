// MenuStats: CPU, RAM and disk in one compact macOS menu bar item, refreshed every second.
//
// Each metric is a slim vertical gauge plus a tiny label over its value:
//   CPU  busy share of all cores since the previous tick (Activity Monitor's CPU load)
//   RAM  memory used (Activity Monitor's "Memory Used"); gauge = share of physical RAM
//   DISK free space, Finder-accurate; gauge = share of the disk in use
// A gauge turns orange from 75% and red from 90%.
// Hovering the item shows a popover with the last minute of CPU and memory, swap, memory pressure
// and disk, until the pointer leaves; clicking pins it open until the next click elsewhere.
//
// Hover is found by checking the pointer position ten times a second (a few comparisons each), since
// on macOS 26 the menu bar item is drawn by Control Center and the app gets no mouse-moved events for it.
//
// Cost per tick is three syscalls (~1 µs total): host_statistics for CPU, host_statistics64 for RAM,
// statfs for disk. The Finder-accurate free space (which counts purgeable space) costs ~5 ms and wakes
// the CacheDelete daemon, so it is read once a minute and its purgeable share is added to statfs.
// The image is only redrawn when what it shows changes, the popover only while it is open, and the
// timer stops while the screen sleeps.
import AppKit
import Darwin

private struct Metric {
    let label: String
    let value: String
    let fraction: Double  // 0...1, how full the gauge is
    let widest: String  // widest value this slot can show, so the item doesn't jitter
}

private func levelColor(_ f: Double, normal: NSColor) -> NSColor {
    if f >= 0.9 { return .systemRed }
    if f >= 0.75 { return .systemOrange }
    return normal
}

private let historyLength = 60  // seconds of CPU and memory the popover charts

final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)

    private let labelFont = NSFont.systemFont(ofSize: 7.5, weight: .semibold)
    private let valueFont = NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .medium)
    private let pageSize = UInt64(vm_kernel_page_size)
    private let physicalRAM = ProcessInfo.processInfo.physicalMemory
    private let cores = ProcessInfo.processInfo.activeProcessorCount
    private let host = mach_host_self()

    private var timer: Timer?
    private var ticks = 0
    private var purgeable: Int64 = 0  // important-usage free minus statfs free, refreshed each minute
    private var diskTotal: Int64 = 0
    private var diskFree: Int64 = 0
    private var ramUsed: UInt64 = 0
    private var cpuPrev: [UInt64]?  // cumulative user, system, idle, nice ticks at the previous read
    private var cpuUser = 0.0
    private var cpuSystem = 0.0
    private var cpuReady = false
    private var cpuHistory: [Double] = []
    private var ramHistory: [Double] = []
    private var shown = ""  // key of what the image shows now

    // Hover popover. Since macOS 26 Control Center draws a copy of the item in each display's menu bar,
    // so the button never sees the mouse: hover is found from the pointer position instead, and the
    // popover hangs from an invisible window placed over the copy being hovered.
    private let popover = NSPopover()
    private let panel = StatsView()
    private let anchor = NSWindow(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: true)
    private var clickMonitor: Any?
    private var hoverTimer: Timer?
    private var lastToggle = Date.distantPast
    private var pendingShow: DispatchWorkItem?
    private var pendingClose: DispatchWorkItem?
    private var pinned = false  // opened by a click: stays until a click elsewhere

    func applicationDidFinishLaunching(_ notification: Notification) {
        if let button = item.button {
            button.imagePosition = .imageOnly
            button.target = self
            button.action = #selector(itemClicked)
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }

        setUpPopover()

        let ws = NSWorkspace.shared.notificationCenter
        ws.addObserver(self, selector: #selector(stop), name: NSWorkspace.screensDidSleepNotification, object: nil)
        ws.addObserver(self, selector: #selector(start), name: NSWorkspace.screensDidWakeNotification, object: nil)
        start()
    }

    @objc private func start() {
        guard timer == nil else { return }
        ticks = 0
        cpuPrev = nil  // don't average over the time the screen slept
        tick()
        let t = Timer(timeInterval: 1, repeats: true) { [weak self] _ in self?.tick() }
        t.tolerance = 0.25  // lets macOS batch this wake-up with others
        RunLoop.main.add(t, forMode: .common)
        timer = t
        // Ten checks a second of where the pointer is; each is a few comparisons.
        let h = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in self?.pointerMoved() }
        h.tolerance = 0.05
        RunLoop.main.add(h, forMode: .common)
        hoverTimer = h
    }

    @objc private func stop() {
        timer?.invalidate()
        timer = nil
        hoverTimer?.invalidate()
        hoverTimer = nil
        closePopover()
    }

    private func openActivityMonitor() {
        closePopover()
        NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: "/System/Applications/Utilities/Activity Monitor.app"),
                                           configuration: NSWorkspace.OpenConfiguration())
    }

    private func tick() {
        if ticks % 60 == 0 { readPurgeable() }
        ticks += 1
        readCPU()
        readRAM()
        readDisk()
        if cpuReady { push(&cpuHistory, cpuUser + cpuSystem) }
        push(&ramHistory, physicalRAM > 0 ? Double(ramUsed) / Double(physicalRAM) : 0)
        render()
        if popover.isShown { updatePanel() }
    }

    private func push(_ history: inout [Double], _ value: Double) {
        history.append(value)
        if history.count > historyLength { history.removeFirst(history.count - historyLength) }
    }

    // MARK: CPU

    private func readCPU() {
        var load = host_cpu_load_info()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.size / MemoryLayout<integer_t>.size)
        let kr = withUnsafeMutablePointer(to: &load) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(host, HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        guard kr == KERN_SUCCESS else { return }
        let t = load.cpu_ticks  // (user, system, idle, nice), summed over all cores
        let now = [UInt64(t.0), UInt64(t.1), UInt64(t.2), UInt64(t.3)]
        defer { cpuPrev = now }
        guard let prev = cpuPrev else { return }
        // Counters are 32-bit and wrap; &- keeps the delta right across a wrap.
        let d = (0..<4).map { Double(UInt32(truncatingIfNeeded: now[$0]) &- UInt32(truncatingIfNeeded: prev[$0])) }
        let total = d.reduce(0, +)
        guard total > 0 else { return }  // e.g. Refresh right after a tick
        cpuUser = (d[0] + d[3]) / total
        cpuSystem = d[1] / total
        cpuReady = true
    }

    // MARK: RAM

    private func readRAM() {
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
        let kr = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(host, HOST_VM_INFO64, $0, &count)
            }
        }
        guard kr == KERN_SUCCESS else { return }
        // Same as Activity Monitor's "Memory Used": app memory + wired + compressed.
        let app = UInt64(max(stats.internal_page_count, stats.purgeable_count) - stats.purgeable_count)
        ramUsed = (app + UInt64(stats.wire_count) + UInt64(stats.compressor_page_count)) * pageSize
    }

    // Read only while the popover is open.
    private func swapUsed() -> UInt64 {
        var swap = xsw_usage()
        var size = MemoryLayout<xsw_usage>.size
        return sysctlbyname("vm.swapusage", &swap, &size, nil, 0) == 0 ? swap.xsu_used : 0
    }

    private func memoryPressure() -> Int32 {  // 1 normal, 2 warning, 4 critical
        var level: Int32 = 0
        var size = MemoryLayout<Int32>.size
        return sysctlbyname("kern.memorystatus_vm_pressure_level", &level, &size, nil, 0) == 0 ? level : 0
    }

    // MARK: Disk

    private func statfsFree() -> Int64? {
        var s = statfs()
        guard statfs("/", &s) == 0 else { return nil }
        return Int64(s.f_bavail) * Int64(s.f_bsize)
    }

    private func readPurgeable() {
        let keys: Set<URLResourceKey> = [.volumeAvailableCapacityForImportantUsageKey, .volumeTotalCapacityKey]
        guard let v = try? URL(fileURLWithPath: "/").resourceValues(forKeys: keys),
              let important = v.volumeAvailableCapacityForImportantUsage,
              let total = v.volumeTotalCapacity,
              let raw = statfsFree() else { return }
        purgeable = max(0, important - raw)
        diskTotal = Int64(total)
    }

    private func readDisk() {
        guard let raw = statfsFree() else { return }
        diskFree = raw + purgeable
    }

    // MARK: Menu bar image

    private func render() {
        let cpuPct = cpuUser + cpuSystem
        let ramPct = physicalRAM > 0 ? Double(ramUsed) / Double(physicalRAM) : 0
        let diskPct = diskTotal > 0 ? 1 - Double(diskFree) / Double(diskTotal) : 0
        let metrics = [
            Metric(label: "CPU", value: cpuReady ? String(format: "%.0f%%", cpuPct * 100) : "–", fraction: cpuPct, widest: "100%"),
            Metric(label: "RAM", value: String(format: "%.1fG", gib(ramUsed)), fraction: ramPct, widest: "88.8G"),
            Metric(label: "DISK", value: diskTotal > 0 ? String(format: "%.1fG", gb(diskFree)) : "?", fraction: diskPct, widest: "888.8G"),
        ]
        // Gauges move in 1/14 steps (one point of height), so redraw only when a value or step changes.
        let key = metrics.map { "\($0.value)|\(Int(($0.fraction * 14).rounded()))" }.joined(separator: ",")
        guard key != shown else { return }
        shown = key
        item.button?.image = makeImage(metrics)
    }

    private func makeImage(_ metrics: [Metric]) -> NSImage {
        let gaugeW: CGFloat = 3, gaugeH: CGFloat = 15, gap: CGFloat = 3, spacing: CGFloat = 9
        let height = NSStatusBar.system.thickness
        let labelAttrs: [NSAttributedString.Key: Any] = [.font: labelFont]
        let valueAttrs: [NSAttributedString.Key: Any] = [.font: valueFont]
        let widths = metrics.map { m in
            ceil(max((m.widest as NSString).size(withAttributes: valueAttrs).width,
                     (m.label as NSString).size(withAttributes: labelAttrs).width))
        }
        let width = zip(metrics, widths).reduce(0) { $0 + gaugeW + gap + $1.1 } + spacing * CGFloat(metrics.count - 1)

        // Drawn at display time, so the colors follow the menu bar's light or dark look.
        return NSImage(size: NSSize(width: width, height: height), flipped: true) { _ in
            var x: CGFloat = 0
            let top = (height - gaugeH) / 2
            for (m, w) in zip(metrics, widths) {
                let track = NSRect(x: x, y: top, width: gaugeW, height: gaugeH)
                NSColor.labelColor.withAlphaComponent(0.22).setFill()
                NSBezierPath(roundedRect: track, xRadius: 1.5, yRadius: 1.5).fill()
                let f = min(max(m.fraction, 0), 1)
                if f > 0 {
                    let h = max(gaugeW, (gaugeH * f).rounded())
                    levelColor(f, normal: .labelColor).setFill()
                    NSBezierPath(roundedRect: NSRect(x: x, y: top + gaugeH - h, width: gaugeW, height: h),
                                 xRadius: 1.5, yRadius: 1.5).fill()
                }
                let tx = x + gaugeW + gap
                var la = labelAttrs
                la[.foregroundColor] = NSColor.secondaryLabelColor
                (m.label as NSString).draw(at: NSPoint(x: tx, y: top - 2.5), withAttributes: la)
                var va = valueAttrs
                va[.foregroundColor] = NSColor.labelColor
                (m.value as NSString).draw(at: NSPoint(x: tx, y: top + 3.5), withAttributes: va)
                x += gaugeW + gap + w + spacing
            }
            return true
        }
    }

    // MARK: Hover popover

    private func setUpPopover() {
        let vc = NSViewController()
        vc.view = panel
        popover.contentViewController = vc
        popover.contentSize = panel.fittingSize
        popover.behavior = .applicationDefined  // opened and closed on hover
        popover.animates = true
        popover.delegate = self

        anchor.isOpaque = false
        anchor.backgroundColor = .clear
        anchor.ignoresMouseEvents = true
        anchor.level = .statusBar
        anchor.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        anchor.isReleasedWhenClosed = false

        panel.onExit = { [weak self] in
            guard let self, !self.pinned else { return }
            self.scheduleClose()
        }
        panel.onActivityMonitor = { [weak self] in self?.openActivityMonitor() }
        panel.onQuit = { NSApp.terminate(nil) }
        // A click on the item lands in Control Center, so it arrives as a click in another app: that is how
        // we see it. Global mouse-moved events don't arrive on macOS 26, so hover is found by polling.
        clickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            self?.mouseDownAnywhere()
        }
    }

    // The button's own action, in case the click reaches it too; toggle() ignores the duplicate.
    @objc private func itemClicked() { toggle() }

    private func mouseDownAnywhere() {
        let p = NSEvent.mouseLocation
        if let r = itemRectUnderPointer(), r.contains(p) {
            toggle()
        } else if popover.isShown, !(panel.window?.frame.contains(p) ?? false) {
            closePopover()
        }
    }

    // A click pins the popover open, or closes it if it is already pinned.
    private func toggle() {
        guard Date().timeIntervalSince(lastToggle) > 0.3 else { return }
        lastToggle = Date()
        if popover.isShown && pinned {
            closePopover()
            return
        }
        pendingShow?.cancel()
        pendingShow = nil
        pendingClose?.cancel()
        pendingClose = nil
        pinned = true
        if popover.isShown { return }  // already open from hovering: now it stays
        if let r = itemRectUnderPointer() { showPopover(at: r) }
    }

    private func itemRectUnderPointer() -> NSRect? {
        let p = NSEvent.mouseLocation
        let screen = NSScreen.screens.first(where: { NSMouseInRect(p, $0.frame, false) }) ?? NSScreen.main
        return screen.flatMap { itemRect(on: $0) }
    }

    // The item's rect on the given screen. Each display's copy sits the same distance from its screen's
    // top-right corner as the one our button reports.
    private func itemRect(on screen: NSScreen) -> NSRect? {
        guard let window = item.button?.window else { return nil }
        let r = window.frame  // the item's full slot, top edge of the screen included
        guard r.width > 0, let home = window.screen ?? NSScreen.screens.first(where: { $0.frame.intersects(r) }) else { return nil }
        return NSRect(x: screen.frame.maxX - (home.frame.maxX - r.minX), y: screen.frame.maxY - (home.frame.maxY - r.minY),
                      width: r.width, height: r.height)
    }

    private func pointerMoved() {  // called by hoverTimer
        if pinned { return }
        let p = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { NSMouseInRect(p, $0.frame, false) }) else { return }
        // Cheap exit for the common case: pointer nowhere near the menu bar and no popover up.
        if !popover.isShown && pendingShow == nil && pendingClose == nil && p.y < screen.frame.maxY - 40 { return }
        if let r = itemRect(on: screen), r.contains(p) {
            pendingClose?.cancel()
            pendingClose = nil
            hoverBegan(at: r)
        } else if pendingShow != nil {
            pendingShow?.cancel()
            pendingShow = nil
        } else if popover.isShown, !(panel.window?.frame.contains(p) ?? false) {
            scheduleClose()
        }
    }

    private func hoverBegan(at rect: NSRect) {
        guard pendingShow == nil else { return }
        if popover.isShown && anchor.frame == rect { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.pendingShow = nil
            self.showPopover(at: rect)
        }
        pendingShow = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: work)  // ignore the pointer just passing by
    }

    private func showPopover(at rect: NSRect) {
        updatePanel()
        anchor.setFrame(rect, display: false)
        anchor.orderFrontRegardless()
        guard let view = anchor.contentView else { return }
        popover.show(relativeTo: view.bounds, of: view, preferredEdge: .minY)
        panel.window?.acceptsMouseMovedEvents = true
    }

    // Leaving the item or the popover closes it, unless the pointer moved from one to the other.
    private func scheduleClose() {
        guard pendingClose == nil else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.pendingClose = nil
            if self.pinned { return }
            let p = NSEvent.mouseLocation
            if self.anchor.frame.contains(p) || (self.panel.window?.frame.contains(p) ?? false) { return }
            self.closePopover()
        }
        pendingClose = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: work)
    }

    private func closePopover() {
        pendingShow?.cancel()
        pendingShow = nil
        pinned = false
        popover.close()
    }

    func popoverDidClose(_ notification: Notification) {
        pinned = false
        anchor.orderOut(nil)
    }

    private func updatePanel() {
        var avg = [Double](repeating: 0, count: 3)
        let load = getloadavg(&avg, 3) > 0 ? avg[0] : 0
        panel.snapshot = StatsView.Snapshot(
            cpu: cpuUser + cpuSystem, cpuUser: cpuUser, cpuSystem: cpuSystem, cpuReady: cpuReady,
            load: load, cores: cores, cpuHistory: cpuHistory,
            ramUsed: gib(ramUsed), ramTotal: gib(physicalRAM), ramHistory: ramHistory,
            swapUsed: gib(swapUsed()), pressure: memoryPressure(),
            diskFree: gb(diskFree), diskTotal: gb(diskTotal))
    }

    private func gb(_ bytes: Int64) -> Double { Double(bytes) / 1_000_000_000 }  // disks use decimal GB, like Finder
    private func gib(_ bytes: UInt64) -> Double { Double(bytes) / 1_073_741_824 }  // RAM uses binary GB, like Activity Monitor
}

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

    private let width: CGFloat = 300
    private let pad: CGFloat = 16
    private let chartH: CGFloat = 34
    private let barH: CGFloat = 6
    private let footerH: CGFloat = 14 + 1 + 10 + 24  // gap, divider, gap, buttons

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
            area.line(to: NSPoint(x: points.last!.x, y: rect.maxY))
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

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
