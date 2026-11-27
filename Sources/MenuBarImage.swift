// The menu bar item: a slim vertical gauge per metric, with a tiny label over its value.
import AppKit

struct Metric {
    let label: String
    let value: String
    let fraction: Double  // 0...1, how full the gauge is
    let widest: String  // widest value this slot can show, so the item doesn't jitter
}

func levelColor(_ f: Double, normal: NSColor) -> NSColor {
    if f >= 0.9 { return .systemRed }
    if f >= 0.75 { return .systemOrange }
    return normal
}

private let labelFont = NSFont.systemFont(ofSize: 7.5, weight: .semibold)
private let valueFont = NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .medium)

func menuBarImage(_ metrics: [Metric]) -> NSImage {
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
