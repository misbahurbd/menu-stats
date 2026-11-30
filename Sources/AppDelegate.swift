import AppKit
import Darwin
import IOKit.ps

final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let sampler = Sampler()

    // Refresh rate: every 2 s while only the menu bar shows, every second while the popover is open.
    private let closedInterval: TimeInterval = 2
    private let openInterval: TimeInterval = 1
    private var timer: Timer?
    private var lastPurgeable = -Double.infinity
    private var lastDisk = -Double.infinity
    private var cpuHistory = History()
    private var netHistory = History()
    private var pressure = Sampler.memoryPressure()
    private var pressureSource: DispatchSourceMemoryPressure?
    private var batterySource: CFRunLoopSource?
    private var battery: Battery?
    private var shown: [Metric] = []  // what the menu bar image shows now
    private var lastRedraw = -Double.infinity

    // Hover popover. Since macOS 26 Control Center draws a copy of the item in each display's menu bar,
    // so the button never sees the mouse: hover is found from the pointer position instead, and the
    // popover hangs from an invisible window placed over the copy being hovered.
    private let popover = NSPopover()
    private let panel = StatsView()
    private let anchor = NSWindow(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: true)
    private var clickMonitor: Any?
    private var hoverTimer: Timer?
    private var hoverInterval: TimeInterval = 0
    private let fastHover: TimeInterval = 0.1  // pointer near the top of a screen, or a popover is up
    private let slowHover: TimeInterval = 0.3  // pointer anywhere else
    private var screenFrames: [NSRect] = []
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
        watchMemoryPressure()

        // No work while nobody can see the menu bar: the screens sleep, or another user is logged in.
        let ws = NSWorkspace.shared.notificationCenter
        ws.addObserver(self, selector: #selector(stop), name: NSWorkspace.screensDidSleepNotification, object: nil)
        ws.addObserver(self, selector: #selector(start), name: NSWorkspace.screensDidWakeNotification, object: nil)
        ws.addObserver(self, selector: #selector(stop), name: NSWorkspace.sessionDidResignActiveNotification, object: nil)
        ws.addObserver(self, selector: #selector(start), name: NSWorkspace.sessionDidBecomeActiveNotification, object: nil)
        start()
    }

    @objc private func start() {
        guard timer == nil else { return }
        sampler.resetRates()  // don't average over the time the screen slept
        cpuHistory.removeAll()
        netHistory.removeAll()
        tick()
        schedule(every: popover.isShown ? openInterval : closedInterval)
        setHoverInterval(slowHover)
    }

    @objc private func stop() {
        timer?.invalidate()
        timer = nil
        hoverTimer?.invalidate()
        hoverTimer = nil
        hoverInterval = 0
        closePopover()
    }

    private func schedule(every interval: TimeInterval, firstIn delay: TimeInterval? = nil) {
        timer?.invalidate()
        let t = Timer(timeInterval: interval, repeats: true) { [weak self] _ in self?.tick() }
        t.tolerance = interval * 0.2  // lets macOS batch this wake-up with others
        if let delay { t.fireDate = Date(timeIntervalSinceNow: delay) }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func openActivityMonitor() {
        closePopover()
        NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: "/System/Applications/Utilities/Activity Monitor.app"),
                                           configuration: NSWorkspace.OpenConfiguration())
    }

    private func tick() {
        let now = ProcessInfo.processInfo.systemUptime
        let open = popover.isShown
        sampler.readCPU()
        sampler.readMemory()
        sampler.readNetwork(at: now)
        // Disk space changes slowly: every 10 s in the background, purgeable space once a minute.
        if now - lastPurgeable >= 60 {
            sampler.readPurgeable()
            lastPurgeable = now
        }
        if open || now - lastDisk >= 10 {
            sampler.readDisk()
            lastDisk = now
        }
        if sampler.cpuReady { cpuHistory.add(now, sampler.cpu) }
        if let down = sampler.netDown, let up = sampler.netUp { netHistory.add(now, down, up) }
        render()
        if open {
            sampler.readCores()
            sampler.readDiskIO(at: now)
            updatePanel()
        }
    }

    // Memory pressure changes are pushed by the kernel, so the menu bar gauge recolors without polling.
    private func watchMemoryPressure() {
        let source = DispatchSource.makeMemoryPressureSource(eventMask: [.normal, .warning, .critical], queue: .main)
        source.setEventHandler { [weak self] in
            guard let self else { return }
            self.pressure = Sampler.memoryPressure()
            self.render()
            if self.popover.isShown { self.updatePanel() }
        }
        source.resume()
        pressureSource = source
    }

    // MARK: Menu bar image

    private func render() {
        let metrics = [
            Metric(label: "CPU", fraction: sampler.cpuReady ? sampler.cpu : nil, level: .cpu(sampler.cpu)),
            Metric(label: "RAM", fraction: sampler.ramFraction, level: .memory(pressure: pressure)),
            Metric(label: "DISK", fraction: sampler.diskTotal > 0 ? sampler.diskFraction : nil, level: .disk(sampler.diskFraction)),
        ]
        // Redrawing the item is most of this app's cost (Control Center copies it to every display),
        // so it only happens when a number or a color changes. At rest CPU wobbles a point between
        // readings (4%, 5%, 4%), so a one-point CPU change alone waits up to 10 s: no flicker, half the redraws.
        guard metrics != shown else { return }
        let now = ProcessInfo.processInfo.systemUptime
        if shown.count == metrics.count, metrics.dropFirst() == shown.dropFirst(), metrics[0].level == shown[0].level,
           let new = metrics[0].percent, let old = shown[0].percent, abs(new - old) <= 1, now - lastRedraw < 10 {
            return
        }
        shown = metrics
        lastRedraw = now
        item.button?.image = menuBarImage(metrics)
        item.button?.setAccessibilityLabel(String(format: "CPU %@ used, memory %@ used, disk %@ used",
                                                  metrics[0].value, metrics[1].value, metrics[2].value))
    }

    // MARK: Hover popover

    private func setUpPopover() {
        panel.showsBattery = Sampler.hasBattery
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
        screenFrames = NSScreen.screens.map(\.frame)
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil,
                                               queue: .main) { [weak self] _ in
            self?.screenFrames = NSScreen.screens.map(\.frame)
        }

        // Battery changes are pushed by powerd; the source is attached only while the popover is open.
        if Sampler.hasBattery {
            batterySource = IOPSNotificationCreateRunLoopSource({ context in
                guard let context else { return }
                Unmanaged<AppDelegate>.fromOpaque(context).takeUnretainedValue().batteryChanged()
            }, Unmanaged.passUnretained(self).toOpaque())?.takeRetainedValue()
        }
    }

    private func batteryChanged() {
        let cycles = battery?.cycles
        battery = Sampler.readBattery()
        battery?.cycles = cycles
        if popover.isShown { updatePanel() }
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
        let screen = screenFrames.first(where: { NSMouseInRect(p, $0, false) }) ?? NSScreen.main?.frame
        return screen.flatMap { itemRect(on: $0) }
    }

    // The item's rect on the screen with the given frame. Each display's copy sits the same distance from
    // its screen's top-right corner as the one our button reports.
    private func itemRect(on screen: NSRect) -> NSRect? {
        guard let window = item.button?.window else { return nil }
        let r = window.frame  // the item's full slot, top edge of the screen included
        guard r.width > 0, let home = window.screen?.frame ?? screenFrames.first(where: { $0.intersects(r) }) else { return nil }
        return NSRect(x: screen.maxX - (home.maxX - r.minX), y: screen.maxY - (home.maxY - r.minY), width: r.width, height: r.height)
    }

    private func setHoverInterval(_ interval: TimeInterval) {
        guard interval != hoverInterval else { return }
        hoverInterval = interval
        hoverTimer?.invalidate()
        let h = Timer(timeInterval: interval, repeats: true) { [weak self] _ in self?.pointerMoved() }
        h.tolerance = interval / 2
        RunLoop.main.add(h, forMode: .common)
        hoverTimer = h
    }

    // Called by hoverTimer: ten times a second near the top of a screen or while the popover is up,
    // about three times a second anywhere else. Each call is a few comparisons.
    private func pointerMoved() {
        let p = NSEvent.mouseLocation
        let screen = screenFrames.first(where: { NSMouseInRect(p, $0, false) })
        let active = popover.isShown || pendingShow != nil || pendingClose != nil
        let nearTop = screen.map { p.y >= $0.maxY - 60 } ?? false
        let wasSlow = hoverInterval == slowHover
        setHoverInterval(!pinned && (active || nearTop) ? fastHover : slowHover)
        guard !pinned, let screen, active || nearTop else { return }
        if let r = itemRect(on: screen), r.contains(p) {
            pendingClose?.cancel()
            pendingClose = nil
            // Caught by a slow check, the pointer has likely been resting there for a while already.
            hoverBegan(at: r, delay: wasSlow ? 0.1 : 0.25)
        } else if pendingShow != nil {
            pendingShow?.cancel()
            pendingShow = nil
        } else if popover.isShown, !(panel.window?.frame.contains(p) ?? false) {
            scheduleClose()
        }
    }

    private func hoverBegan(at rect: NSRect, delay: TimeInterval) {
        guard pendingShow == nil else { return }
        if popover.isShown && anchor.frame == rect { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.pendingShow = nil
            self.showPopover(at: rect)
        }
        pendingShow = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)  // ignore the pointer just passing by
    }

    private func showPopover(at rect: NSRect) {
        if !popover.isShown { beginDetail() }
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
        endDetail()
    }

    // While the popover is open: per-core load, disk read/write, battery, and a refresh every second.
    // The first fresh numbers come half a second after opening, once the rates have a baseline.
    private func beginDetail() {
        sampler.resetDetailRates()
        sampler.readCores()
        sampler.readDiskIO(at: ProcessInfo.processInfo.systemUptime)
        if Sampler.hasBattery {
            battery = Sampler.readBattery()
            battery?.cycles = Sampler.batteryCycles()
        }
        if let source = batterySource { CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes) }
        if timer != nil { schedule(every: openInterval, firstIn: 0.5) }
    }

    private func endDetail() {
        if let source = batterySource { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        if timer != nil { schedule(every: closedInterval) }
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
        let latest = Sampler.memoryPressure()  // the pressure source covers changes; this is a cheap check
        if latest != pressure {
            pressure = latest
            render()
        }
        var load = 0.0
        if getloadavg(&load, 1) < 1 { load = 0 }

        var s = StatsView.Snapshot()
        s.cpuUser = sampler.cpuUser
        s.cpuSystem = sampler.cpuSystem
        s.cpuReady = sampler.cpuReady
        s.cores = sampler.cores
        s.coreCount = sampler.coreCount
        s.load = load
        s.thermal = ProcessInfo.processInfo.thermalState
        s.uptime = Date().timeIntervalSince(sampler.bootTime)
        s.cpuHistory = cpuHistory
        s.memUsed = Double(sampler.ramUsed)
        s.memTotal = Double(sampler.physicalRAM)
        s.swap = Double(sampler.swapUsed())
        s.compressed = Double(sampler.compressed)
        s.pressure = pressure
        s.diskUsed = Double(sampler.diskUsed)
        s.diskTotal = Double(sampler.diskTotal)
        s.diskRead = sampler.diskRead
        s.diskWrite = sampler.diskWrite
        s.netDown = sampler.netDown
        s.netUp = sampler.netUp
        s.netHistory = netHistory
        s.battery = battery
        panel.snapshot = s
    }
}
