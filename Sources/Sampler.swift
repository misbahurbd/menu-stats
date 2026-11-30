// Reads the numbers with the cheapest native call for each, and keeps the counters rates are computed from.
//
// Always read (every tick): CPU, memory, network. A few syscalls, about 15 µs in all.
// Read every 10 s, or every tick while the popover is open: disk space (statfs).
// Read once a minute: purgeable disk space (about 5 ms, and it wakes the CacheDelete daemon).
// Read only while the popover is open: per-core load, disk read/write, swap, battery.
import Darwin
import Foundation
import IOKit
import IOKit.ps

final class Sampler {
    let physicalRAM = ProcessInfo.processInfo.physicalMemory
    let coreCount = ProcessInfo.processInfo.activeProcessorCount
    private let pageSize = UInt64(vm_kernel_page_size)
    private let host = mach_host_self()

    // MARK: CPU

    private(set) var cpuUser = 0.0
    private(set) var cpuSystem = 0.0
    private(set) var cpuReady = false
    private var cpuPrev: (UInt32, UInt32, UInt32, UInt32)?  // cumulative user, system, idle, nice ticks
    var cpu: Double { cpuUser + cpuSystem }

    func readCPU() {
        var load = host_cpu_load_info()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.size / MemoryLayout<integer_t>.size)
        let kr = withUnsafeMutablePointer(to: &load) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics(host, HOST_CPU_LOAD_INFO, $0, &count) }
        }
        guard kr == KERN_SUCCESS else { return }
        let now = load.cpu_ticks  // (user, system, idle, nice), summed over all cores
        defer { cpuPrev = now }
        guard let prev = cpuPrev else { return }
        // Counters are 32-bit and wrap; &- keeps the delta right across a wrap.
        let user = Double(now.0 &- prev.0) + Double(now.3 &- prev.3)
        let system = Double(now.1 &- prev.1)
        let total = user + system + Double(now.2 &- prev.2)
        guard total > 0 else { return }
        cpuUser = user / total
        cpuSystem = system / total
        cpuReady = true
    }

    // Per-core busy share, for the popover only.
    private(set) var cores: [Double] = []
    private var corePrev: [UInt32] = []
    private var coreNow: [UInt32] = []

    func readCores() {
        var cpuCount: natural_t = 0
        var info: processor_info_array_t?
        var infoCount: mach_msg_type_number_t = 0
        guard host_processor_info(host, PROCESSOR_CPU_LOAD_INFO, &cpuCount, &info, &infoCount) == KERN_SUCCESS, let info else { return }
        defer {
            vm_deallocate(mach_task_self_, vm_address_t(UInt(bitPattern: info)), vm_size_t(Int(infoCount) * MemoryLayout<integer_t>.stride))
        }
        let n = Int(cpuCount), states = Int(CPU_STATE_MAX)
        coreNow.removeAll(keepingCapacity: true)
        for i in 0..<n * states { coreNow.append(UInt32(bitPattern: info[i])) }
        if corePrev.count == coreNow.count {
            if cores.count != n { cores = [Double](repeating: 0, count: n) }
            for c in 0..<n {
                let o = c * states
                var total = 0.0
                for s in 0..<states { total += Double(coreNow[o + s] &- corePrev[o + s]) }
                let idle = Double(coreNow[o + Int(CPU_STATE_IDLE)] &- corePrev[o + Int(CPU_STATE_IDLE)])
                cores[c] = total > 0 ? 1 - idle / total : 0
            }
        }
        swap(&corePrev, &coreNow)
    }

    // MARK: Memory

    private(set) var ramUsed: UInt64 = 0
    private(set) var compressed: UInt64 = 0
    var ramFraction: Double { physicalRAM > 0 ? Double(ramUsed) / Double(physicalRAM) : 0 }

    func readMemory() {
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
        let kr = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics64(host, HOST_VM_INFO64, $0, &count) }
        }
        guard kr == KERN_SUCCESS else { return }
        // Same as Activity Monitor's "Memory Used": app memory + wired + compressed.
        let app = UInt64(max(stats.internal_page_count, stats.purgeable_count) - stats.purgeable_count)
        compressed = UInt64(stats.compressor_page_count) * pageSize
        ramUsed = (app + UInt64(stats.wire_count)) * pageSize + compressed
    }

    func swapUsed() -> UInt64 {
        var swap = xsw_usage()
        var size = MemoryLayout<xsw_usage>.size
        return sysctlbyname("vm.swapusage", &swap, &size, nil, 0) == 0 ? swap.xsu_used : 0
    }

    static func memoryPressure() -> Int32 {  // 1 normal, 2 warning, 4 critical
        var level: Int32 = 0
        var size = MemoryLayout<Int32>.size
        return sysctlbyname("kern.memorystatus_vm_pressure_level", &level, &size, nil, 0) == 0 ? level : 0
    }

    // MARK: Disk space

    // Available counts purgeable space, as Finder does, so used + available = total.
    private(set) var diskTotal: Int64 = 0
    private(set) var diskAvailable: Int64 = 0
    private var purgeable: Int64 = 0  // Finder's available minus statfs free
    var diskUsed: Int64 { max(0, diskTotal - diskAvailable) }
    var diskFraction: Double { diskTotal > 0 ? Double(diskUsed) / Double(diskTotal) : 0 }

    private func statfsFree() -> Int64? {
        var s = statfs()
        guard statfs("/", &s) == 0 else { return nil }
        return Int64(s.f_bavail) * Int64(s.f_bsize)
    }

    func readPurgeable() {
        let keys: Set<URLResourceKey> = [.volumeAvailableCapacityForImportantUsageKey, .volumeTotalCapacityKey]
        guard let v = try? URL(fileURLWithPath: "/").resourceValues(forKeys: keys),
              let important = v.volumeAvailableCapacityForImportantUsage,
              let total = v.volumeTotalCapacity,
              let raw = statfsFree() else { return }
        purgeable = max(0, important - raw)
        diskTotal = Int64(total)
    }

    func readDisk() {
        guard let raw = statfsFree() else { return }
        diskAvailable = min(raw + purgeable, diskTotal)
    }

    // MARK: Rates (disk read/write, network)

    private struct Counter {
        var a: UInt64 = 0, b: UInt64 = 0, t = 0.0, valid = false

        // Updates the counter and returns the two rates per second, or nil on the first read.
        mutating func rates(_ a: UInt64, _ b: UInt64, at t: Double) -> (Double, Double)? {
            defer { self = Counter(a: a, b: b, t: t, valid: true) }
            let dt = t - self.t
            guard valid, dt > 0.05 else { return nil }
            // A counter that went down (an interface or disk went away) counts as no traffic.
            return (a >= self.a ? Double(a - self.a) / dt : 0, b >= self.b ? Double(b - self.b) / dt : 0)
        }
    }

    private(set) var diskRead: Double?
    private(set) var diskWrite: Double?
    private var diskIO = Counter()

    // Sums the byte counters of every block storage driver. About 0.1 ms, so only while the popover is open.
    func readDiskIO(at t: Double) {
        var iter: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOBlockStorageDriver"), &iter) == KERN_SUCCESS else { return }
        defer { IOObjectRelease(iter) }
        var read: UInt64 = 0, written: UInt64 = 0
        var service = IOIteratorNext(iter)
        while service != 0 {
            if let stats = IORegistryEntryCreateCFProperty(service, "Statistics" as CFString, kCFAllocatorDefault, 0)?
                .takeRetainedValue() as? NSDictionary {
                read += (stats["Bytes (Read)"] as? NSNumber)?.uint64Value ?? 0
                written += (stats["Bytes (Write)"] as? NSNumber)?.uint64Value ?? 0
            }
            IOObjectRelease(service)
            service = IOIteratorNext(iter)
        }
        if let (r, w) = diskIO.rates(read, written, at: t) {
            diskRead = r
            diskWrite = w
        }
    }

    private(set) var netDown: Double?
    private(set) var netUp: Double?
    private var net = Counter()
    private var interfaces: [Int32] = []  // indexes of the interfaces counted
    private var interfacesFound = -Double.infinity

    // Wi-Fi and Ethernet byte counters (64-bit), one small sysctl per interface that carries traffic:
    // usually just one or two, about 10 µs in all. Listing every interface costs ten times more, so the
    // list is refreshed once a minute, or as soon as one of them goes away.
    func readNetwork(at t: Double) {
        if t - interfacesFound >= 60 {
            findInterfaces()
            interfacesFound = t
        }
        var down: UInt64 = 0, up: UInt64 = 0
        for index in interfaces {
            guard let d = interfaceData(index) else {
                interfacesFound = -.infinity
                continue
            }
            down &+= d.ifi_ibytes
            up &+= d.ifi_obytes
        }
        if let (d, u) = net.rates(down, up, at: t) {
            netDown = d
            netUp = u
        }
    }

    private func interfaceData(_ index: Int32) -> if_data64? {
        var mib: [Int32] = [CTL_NET, PF_LINK, NETLINK_GENERIC, IFMIB_IFDATA, index, IFDATA_GENERAL]
        var data = ifmibdata()
        var size = MemoryLayout<ifmibdata>.size
        return sysctl(&mib, 6, &data, &size, nil, 0) == 0 ? data.ifmd_data : nil
    }

    // Ethernet-type interfaces (Wi-Fi included) that are up and have carried traffic. VPN tunnels and
    // bridges aren't Ethernet-type, and virtual machines' interfaces (vmenet) are skipped, so the same
    // bytes aren't counted twice.
    private func findInterfaces() {
        guard let list = if_nameindex() else { return }
        defer { if_freenameindex(list) }
        var found: [Int32] = []
        var i = 0
        while list[i].if_index != 0 {
            let index = Int32(list[i].if_index)
            if strncmp(list[i].if_name, "vmenet", 6) != 0, let d = interfaceData(index),
               Int32(d.ifi_type) == IFT_ETHER, d.ifi_ibytes > 0 || d.ifi_obytes > 0 {
                found.append(index)
            }
            i += 1
        }
        if found != interfaces {
            interfaces = found
            net = Counter()  // a different set of counters: start the rate over rather than show a jump
        }
    }

    // After sleep, or when the popover opens, rates start over instead of averaging across the gap.
    func resetRates() {
        cpuPrev = nil
        net = Counter()
        interfacesFound = -.infinity
        resetDetailRates()
    }

    // The popover-only rates, which go stale while it is closed.
    func resetDetailRates() {
        diskIO = Counter()
        diskRead = nil
        diskWrite = nil
        corePrev.removeAll(keepingCapacity: true)
        cores.removeAll(keepingCapacity: true)
    }

    // MARK: Battery

    static let hasBattery: Bool = readBattery() != nil

    // Charge and state from the power source list (the same source as the menu bar battery).
    static func readBattery() -> Battery? {
        guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
        for source in list {
            guard let d = IOPSGetPowerSourceDescription(blob, source)?.takeUnretainedValue() as? [String: Any],
                  d[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
                  let current = d[kIOPSCurrentCapacityKey] as? Int,
                  let max = d[kIOPSMaxCapacityKey] as? Int, max > 0 else { continue }
            var b = Battery()
            b.charge = Double(current) / Double(max)
            b.charging = d[kIOPSIsChargingKey] as? Bool ?? false
            b.onAC = d[kIOPSPowerSourceStateKey] as? String == kIOPSACPowerValue
            b.charged = d[kIOPSIsChargedKey] as? Bool ?? (current >= max)
            let minutes = d[b.charging ? kIOPSTimeToFullChargeKey : kIOPSTimeToEmptyKey] as? Int ?? -1
            b.minutes = minutes > 0 && (b.charging || !b.onAC) ? minutes : nil
            return b
        }
        return nil
    }

    // The exact cycle count System Information shows. Changes about once a day, so read on opening.
    static func batteryCycles() -> Int? {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        return IORegistryEntryCreateCFProperty(service, "CycleCount" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? Int
    }

    // MARK: System

    // Boot time, read once; uptime includes time asleep, like `uptime`.
    let bootTime: Date = {
        var tv = timeval()
        var size = MemoryLayout<timeval>.size
        guard sysctlbyname("kern.boottime", &tv, &size, nil, 0) == 0 else { return Date() }
        return Date(timeIntervalSince1970: Double(tv.tv_sec) + Double(tv.tv_usec) / 1_000_000)
    }()
}
