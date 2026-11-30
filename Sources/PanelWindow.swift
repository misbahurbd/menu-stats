import AppKit

// The window the stats hang in, below the menu bar item: a borderless panel with the system's menu
// material and rounded corners, like Control Center's, without a popover's arrow. It never becomes key
// or activates the app, so whatever you were typing in keeps focus; its buttons take the first click.
final class PanelWindow: NSPanel {
    private let content: NSView

    init(content: NSView) {
        self.content = content
        super.init(contentRect: NSRect(origin: .zero, size: content.fittingSize),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        level = .popUpMenu
        collectionBehavior = [.canJoinAllSpaces, .transient, .ignoresCycle, .fullScreenAuxiliary]
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        animationBehavior = .none
        acceptsMouseMovedEvents = true

        let effect = NSVisualEffectView()
        effect.material = .menu
        effect.blendingMode = .behindWindow
        effect.state = .active
        effect.maskImage = Self.roundedMask(radius: StatsView.cornerRadius)  // rounds the blur and the shadow together
        contentView = effect
        effect.addSubview(content)
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    private static func roundedMask(radius: CGFloat) -> NSImage {
        let edge = radius * 2 + 1
        let image = NSImage(size: NSSize(width: edge, height: edge), flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            return true
        }
        image.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
        image.resizingMode = .stretch
        return image
    }

    // Places the panel just below `item` (in screen coordinates), centred on it and kept on its screen.
    func show(below item: NSRect) {
        let size = content.fittingSize
        let screen = NSScreen.screens.first(where: { $0.frame.intersects(item) })?.visibleFrame ?? NSScreen.main?.visibleFrame ?? .zero
        var x = item.midX - size.width / 2
        x = min(max(x, screen.minX + 8), screen.maxX - 8 - size.width)
        let top = min(item.minY, screen.maxY) - 6
        setFrame(NSRect(x: x, y: top - size.height, width: size.width, height: size.height), display: false)
        content.frame = NSRect(origin: .zero, size: size)
        if !isVisible {
            alphaValue = 0
            orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.12
                animator().alphaValue = 1
            }
        }
    }

    // Follows the content's new height, keeping the top edge where it is.
    func fitContent() {
        let size = content.fittingSize
        guard size != frame.size else { return }
        let top = frame.maxY
        setFrame(NSRect(x: frame.minX, y: top - size.height, width: size.width, height: size.height), display: true)
        content.frame = NSRect(origin: .zero, size: size)
    }
}
