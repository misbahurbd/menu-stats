import AppKit

// The popover's settings page: what the menu bar item shows for each metric and which sections the
// popover shows. Only checkboxes, so it works in the popover without bringing the app to the front.
final class SettingsView: NSView {
    var preferences = Preferences() { didSet { sync() } }
    var showsBattery = false { didSet { if showsBattery != oldValue { layoutControls() } } }
    var onChange: (Preferences) -> Void = { _ in }
    var onLoginToggle: (Bool) -> Void = { _ in }
    private(set) var height: CGFloat = 0

    func setLogin(on: Bool, available: Bool) {
        loginBox.state = on ? .on : .off
        loginBox.isEnabled = available
        loginBox.toolTip = available ? nil : "Move MenuStats to your Applications folder first"
    }

    private struct Toggle {
        let title: String
        let get: (Preferences) -> Bool
        let set: (inout Preferences, Bool) -> Void
    }

    private enum Row {
        case heading(String)
        case toggles(String, [Toggle?])  // row label, then up to three columns (nil leaves a column empty)
        case login
    }

    private static func reading(_ title: String, _ r: Preferences.Reading, _ path: WritableKeyPath<Preferences, Set<Preferences.Reading>>) -> Toggle {
        Toggle(title: title, get: { $0[keyPath: path].contains(r) },
               set: { p, on in if on { p[keyPath: path].insert(r) } else { p[keyPath: path].remove(r) } })
    }

    private static func section(_ title: String, _ s: Preferences.Section) -> Toggle {
        Toggle(title: title, get: { $0.sections.contains(s) },
               set: { p, on in if on { p.sections.insert(s) } else { p.sections.remove(s) } })
    }

    private var rows: [Row] {
        [.heading("Menu Bar"),
         .toggles("CPU", [Toggle(title: "% used", get: { $0.cpu }, set: { $0.cpu = $1 })]),
         .toggles("Memory", [Self.reading("% used", .percent, \.memory), Self.reading("Used", .used, \.memory),
                             Self.reading("Available", .available, \.memory)]),
         .toggles("Disk", [Self.reading("% used", .percent, \.disk), Self.reading("Used", .used, \.disk),
                           Self.reading("Available", .available, \.disk)]),
         .toggles("", [Toggle(title: "Gauges", get: { $0.gauges }, set: { $0.gauges = $1 })]),
         .heading("Popover"),
         .toggles("Sections", [Self.section("CPU", .cpu), Self.section("Cores", .cores), Self.section("Memory", .memory)]),
         .toggles("", [Self.section("Disk", .disk), Self.section("Network", .network),
                       showsBattery ? Self.section("Battery", .battery) : nil]),
         .heading("General"),
         .login]
    }

    private var toggles: [Toggle] = []
    private var boxes: [NSButton] = []
    private var labels: [(String, NSPoint, Bool)] = []  // text, origin, is heading
    private lazy var loginBox = FirstClickButton(checkboxWithTitle: "Open at login", target: self, action: #selector(loginToggled))

    private let width: CGFloat = StatsView.width
    private let pad: CGFloat = 16
    private let labelColumn: CGFloat = 72
    private let column: CGFloat = 84

    override var isFlipped: Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        loginBox.font = .systemFont(ofSize: 12)
        addSubview(loginBox)
        layoutControls()
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    private func layoutControls() {
        boxes.forEach { $0.removeFromSuperview() }
        boxes.removeAll()
        toggles.removeAll()
        labels.removeAll()
        var y: CGFloat = 12
        for row in rows {
            switch row {
            case .heading(let title):
                if y > 12 { y += 8 }
                labels.append((title, NSPoint(x: pad, y: y), true))
                y += 22
            case .toggles(let label, let items):
                if !label.isEmpty { labels.append((label, NSPoint(x: pad, y: y + 2), false)) }
                for (i, toggle) in items.enumerated() {
                    guard let toggle else { continue }
                    let box = FirstClickButton(checkboxWithTitle: toggle.title, target: self, action: #selector(toggled))
                    box.font = .systemFont(ofSize: 12)
                    box.tag = toggles.count
                    box.frame = NSRect(x: pad + labelColumn + CGFloat(i) * column, y: y, width: column - 4, height: 20)
                    toggles.append(toggle)
                    boxes.append(box)
                    addSubview(box)
                }
                y += 24
            case .login:
                loginBox.frame = NSRect(x: pad + labelColumn, y: y, width: 160, height: 20)
                y += 24
            }
        }
        height = y + 6 + 1 + 9  // gap, divider, gap
        setFrameSize(NSSize(width: width, height: height))
        sync()
        needsDisplay = true
    }

    private func sync() {
        for (box, toggle) in zip(boxes, toggles) { box.state = toggle.get(preferences) ? .on : .off }
    }

    @objc private func toggled(_ sender: NSButton) {
        var p = preferences
        toggles[sender.tag].set(&p, sender.state == .on)
        preferences = p
        onChange(p)
    }

    @objc private func loginToggled() { onLoginToggle(loginBox.state == .on) }

    private static let headingAttrs: [NSAttributedString.Key: Any] = [
        .font: NSFont.systemFont(ofSize: 13, weight: .semibold), .foregroundColor: NSColor.labelColor]
    private static let labelAttrs: [NSAttributedString.Key: Any] = [
        .font: NSFont.systemFont(ofSize: 12), .foregroundColor: NSColor.secondaryLabelColor]

    override func draw(_ dirtyRect: NSRect) {
        for (text, origin, heading) in labels {
            (text as NSString).draw(at: origin, withAttributes: heading ? Self.headingAttrs : Self.labelAttrs)
        }
        NSColor.separatorColor.setFill()
        NSRect(x: pad, y: height - 10, width: width - pad * 2, height: 1).fill()
    }
}
