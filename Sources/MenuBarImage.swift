// The menu bar item: one slot per reading chosen in Settings, each a tiny label over its value, with a
// slim vertical gauge (the share in use) before the first slot of each metric.
import AppKit

struct Metric: Equatable {
    let label: String  // "RAM", "RAM USED", "DISK FREE"
    let value: String  // "71%", "11.4G"
    let widest: String  // widest value this slot can show, so the item doesn't jitter
    let gauge: Int?  // 0...100 share in use, or nil for no gauge
    let level: Level
}

private let labelFont = NSFont.systemFont(ofSize: 7.5, weight: .semibold)
private let valueFont = NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .medium)

func menuBarImage(_ metrics: [Metric]) -> NSImage {
    let gaugeW: CGFloat = 3, gaugeH: CGFloat = 15, gap: CGFloat = 3, spacing: CGFloat = 9
    let height = NSStatusBar.system.thickness
    let labelAttrs: [NSAttributedString.Key: Any] = [.font: labelFont, .foregroundColor: NSColor.secondaryLabelColor]
    let valueAttrs: [NSAttributedString.Key: Any] = [.font: valueFont, .foregroundColor: NSColor.labelColor]
    let widths = metrics.map { m in
        ceil(max((m.widest as NSString).size(withAttributes: valueAttrs).width,
                 (m.label as NSString).size(withAttributes: labelAttrs).width)) + (m.gauge != nil ? gaugeW + gap : 0)
    }
    let width = widths.reduce(0, +) + spacing * CGFloat(max(0, metrics.count - 1))

    // Drawn at display time, so the colors follow the menu bar's light or dark look.
    return NSImage(size: NSSize(width: width, height: height), flipped: true) { _ in
        var x: CGFloat = 0
        let top = (height - gaugeH) / 2
        for (m, w) in zip(metrics, widths) {
            var tx = x
            if let p = m.gauge {
                let track = NSRect(x: x, y: top, width: gaugeW, height: gaugeH)
                NSColor.labelColor.withAlphaComponent(0.22).setFill()
                NSBezierPath(roundedRect: track, xRadius: 1.5, yRadius: 1.5).fill()
                if p > 0 {
                    let h = max(gaugeW, (gaugeH * CGFloat(p) / 100).rounded())
                    m.level.color(.labelColor).setFill()
                    NSBezierPath(roundedRect: NSRect(x: x, y: top + gaugeH - h, width: gaugeW, height: h),
                                 xRadius: 1.5, yRadius: 1.5).fill()
                }
                tx += gaugeW + gap
            }
            (m.label as NSString).draw(at: NSPoint(x: tx, y: top - 2.5), withAttributes: labelAttrs)
            var va = valueAttrs
            if m.gauge == nil { va[.foregroundColor] = m.level.color(.labelColor) }  // no gauge to carry the color
            (m.value as NSString).draw(at: NSPoint(x: tx, y: top + 3.5), withAttributes: va)
            x += w + spacing
        }
        return true
    }
}
