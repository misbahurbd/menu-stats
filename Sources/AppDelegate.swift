import AppKit
import Darwin

final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)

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
        // Opening it again (from Finder, say) while it already runs would add a second item.
        if let id = Bundle.main.bundleIdentifier,
           NSRunningApplication.runningApplications(withBundleIdentifier: id).contains(where: { $0 != .current }) {
            NSApp.terminate(nil)
            return
        }
        setUpLoginOnFirstRun()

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
        item.button?.image = menuBarImage(metrics)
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
        panel.onLoginToggle = { [weak self] on in
            self?.setOpensAtLogin(on)
            self?.refreshLoginBox()
        }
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
        refreshLoginBox()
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

    // MARK: Open at login

    // A per-user launch agent: works on every supported macOS and needs no signing. install.sh writes
    // the same file, so both ways of installing agree on whether it opens at login.
    private let loginLabel = "io.github.misbahurbd.menustats"
    private var loginPlist: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/LaunchAgents/\(loginLabel).plist")
    }

    private var inApplicationsFolder: Bool {
        let path = Bundle.main.bundlePath
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return path.hasPrefix("/Applications/") || path.hasPrefix(home + "/Applications/")
    }

    private var opensAtLogin: Bool {
        guard let plist = NSDictionary(contentsOf: loginPlist), let args = plist["ProgramArguments"] as? [String] else { return false }
        return args.first == Bundle.main.executablePath
    }

    private func setOpensAtLogin(_ on: Bool) {
        if on {
            guard inApplicationsFolder, let exe = Bundle.main.executablePath else { return }
            try? FileManager.default.createDirectory(at: loginPlist.deletingLastPathComponent(), withIntermediateDirectories: true)
            let plist: NSDictionary = ["Label": loginLabel, "ProgramArguments": [exe], "RunAtLoad": true,
                                       "LimitLoadToSessionType": "Aqua"]
            plist.write(to: loginPlist, atomically: true)
        } else {
            try? FileManager.default.removeItem(at: loginPlist)
        }
    }

    // First launch from an Applications folder turns "Open at login" on; after that it's the user's choice.
    private func setUpLoginOnFirstRun() {
        let key = "loginItemConfigured"
        guard inApplicationsFolder, !UserDefaults.standard.bool(forKey: key) else { return }
        if !opensAtLogin { setOpensAtLogin(true) }
        UserDefaults.standard.set(true, forKey: key)
    }

    private func refreshLoginBox() {
        panel.setLogin(on: opensAtLogin, available: inApplicationsFolder)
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
