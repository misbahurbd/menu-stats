// Shared by the app and the screenshot renderer: severity levels, chart history, and how numbers are
// written, so every metric in the menu bar and the popover follows the same conventions.
import AppKit

// MARK: Levels

// Severity drives the only colors besides the accent: orange for "worth a look", red for "near the limit".
// Each metric has its own thresholds, chosen so a color always means something you can act on.
enum Level: Int {
    case normal, warning, critical

    func color(_ normal: NSColor) -> NSColor {
        switch self {
        case .normal: return normal
        case .warning: return .systemOrange
        case .critical: return .systemRed
        }
    }

    static func cpu(_ used: Double) -> Level { used >= 0.9 ? .critical : used >= 0.75 ? .warning : .normal }
    // High memory use is normal on macOS (it caches files); pressure is what tells you memory is short.
    static func memory(pressure: Int32) -> Level { pressure >= 4 ? .critical : pressure >= 2 ? .warning : .normal }
    static func disk(_ used: Double) -> Level { used >= 0.95 ? .critical : used >= 0.9 ? .warning : .normal }
    static func battery(_ charge: Double, charging: Bool) -> Level {
        charging ? .normal : charge <= 0.1 ? .critical : charge <= 0.2 ? .warning : .normal
    }
    static func thermal(_ state: ProcessInfo.ThermalState) -> Level {
        switch state {
        case .serious: return .warning
        case .critical: return .critical
        default: return .normal
        }
    }
}

// MARK: History

let historyWindow: Double = 120  // seconds the popover charts span

// Timestamped samples for a chart, so samples taken every 2 s (popover closed) and every 1 s (open)
// sit at their true place on the time axis. `a` and `b` are one or two series (download and upload).
struct History {
    struct Point { var t, a, b: Double }
    private(set) var points: [Point] = []

    mutating func add(_ t: Double, _ a: Double, _ b: Double = 0) {
        points.append(Point(t: t, a: a, b: b))
        // Keep one point older than the window so the line reaches the chart's left edge.
        var drop = 0
        while points.count - drop > 2 && points[drop + 1].t < t - historyWindow { drop += 1 }
        if drop > 0 { points.removeFirst(drop) }
    }

    mutating func removeAll() { points.removeAll(keepingCapacity: true) }

    var peak: Double { points.reduce(0) { max($0, $1.a, $1.b) } }
}

// MARK: Battery

struct Battery {
    var charge = 0.0  // 0...1
    var charging = false
    var onAC = false
    var charged = false
    var minutes: Int?  // to full while charging, to empty on battery; nil while macOS estimates
    var cycles: Int?

    var status: String {
        if charging { return "Charging" }
        if !onAC { return "On battery" }
        return charged ? "Charged" : "Not charging"
    }
}

// MARK: Formatting

// One way of writing each kind of number everywhere:
//   percent  "42%"
//   sizes    "11.4 GB", "245 GB", "512 MB": one decimal below 100, none above, no trailing ".0"
//            memory in binary units (as Activity Monitor), disk and network in decimal (as Finder)
//   rates    a size per second, "1.2 MB/s"
//   times    "3d 4h", "4h 12m", "12m"
enum Format {
    static func percent(_ fraction: Double) -> String {
        "\(Int((min(max(fraction, 0), 1) * 100).rounded()))%"
    }

    static func bytes(_ n: Double, binary: Bool = false) -> String {
        let base = binary ? 1024.0 : 1000.0
        let units = ["KB", "MB", "GB", "TB", "PB"]
        var v = max(n, 0) / base
        var i = 0
        while v >= 999.5 && i < units.count - 1 {
            v /= base
            i += 1
        }
        var s = String(format: v < 99.95 ? "%.1f" : "%.0f", v)
        if s.hasSuffix(".0") { s.removeLast(2) }
        return s + " " + units[i]
    }

    static func rate(_ bytesPerSecond: Double?) -> String {
        bytesPerSecond.map { bytes($0) + "/s" } ?? "–"
    }

    static func duration(minutes: Int) -> String {
        let d = minutes / 1440, h = minutes / 60 % 24, m = minutes % 60
        if d > 0 { return "\(d)d \(h)h" }
        if h > 0 { return "\(h)h \(m)m" }
        return "\(m)m"
    }

    static func thermal(_ state: ProcessInfo.ThermalState) -> String {
        switch state {
        case .nominal: return "Normal"
        case .fair: return "Fair"
        case .serious: return "Serious"
        case .critical: return "Critical"
        @unknown default: return "–"
        }
    }

    static func pressure(_ level: Int32) -> String {
        switch level {
        case 4: return "Critical"
        case 2: return "Warning"
        case 1: return "Normal"
        default: return "–"
        }
    }
}
