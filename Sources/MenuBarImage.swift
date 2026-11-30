// The menu bar item: a slim vertical gauge per metric, with a tiny label over its value.
// Every slot shows the same thing, the share in use, so the number and the gauge always agree.
import AppKit

struct Metric: Equatable {
    let label: String
    let percent: Int?  // 0...100, nil while not known yet
    let level: Level

    init(label: String, fraction: Double?, level: Level) {
        self.label = label
        self.percent = fraction.map { Int((min(max($0, 0), 1) * 100).rounded()) }
        self.level = level
    }

    var value: String { percent.map { "\($0)%" } ?? "–" }
}

private let labelFont = NSFont.systemFont(ofSize: 7.5, weight: .semibold)
private let valueFont = NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .medium)

func menuBarImage(_ metrics: [Metric]) -> NSImage {
    let gaugeW: CGFloat = 3, gaugeH: CGFloat = 15, gap: CGFloat = 3, spacing: CGFloat = 9
    let height = NSStatusBar.system.thickness
    let labelAttrs: [NSAttributedString.Key: Any] = [.font: labelFont, .foregroundColor: NSColor.secondaryLabelColor]
    let valueAttrs: [NSAttributedString.Key: Any] = [.font: valueFont, .foregroundColor: NSColor.labelColor]
    let widest = ("100%" as NSString).size(withAttributes: valueAttrs).width  // fixed slots, so the item never jitters
    let widths = metrics.map { ceil(max(widest, ($0.label as NSString).size(withAttributes: labelAttrs).width)) }
    let width = widths.reduce(0) { $0 + gaugeW + gap + $1 } + spacing * CGFloat(metrics.count - 1)

    // Drawn at display time, so the colors follow the menu bar's light or dark look.
    return NSImage(size: NSSize(width: width, height: height), flipped: true) { _ in
        var x: CGFloat = 0
        let top = (height - gaugeH) / 2
        for (m, w) in zip(metrics, widths) {
            let track = NSRect(x: x, y: top, width: gaugeW, height: gaugeH)
            NSColor.labelColor.withAlphaComponent(0.22).setFill()
            NSBezierPath(roundedRect: track, xRadius: 1.5, yRadius: 1.5).fill()
            if let p = m.percent, p > 0 {
                let h = max(gaugeW, (gaugeH * CGFloat(p) / 100).rounded())
                m.level.color(.labelColor).setFill()
                NSBezierPath(roundedRect: NSRect(x: x, y: top + gaugeH - h, width: gaugeW, height: h),
                             xRadius: 1.5, yRadius: 1.5).fill()
            }
            let tx = x + gaugeW + gap
            (m.label as NSString).draw(at: NSPoint(x: tx, y: top - 2.5), withAttributes: labelAttrs)
            (m.value as NSString).draw(at: NSPoint(x: tx, y: top + 3.5), withAttributes: valueAttrs)
            x += gaugeW + gap + w + spacing
        }
        return true
    }
}
