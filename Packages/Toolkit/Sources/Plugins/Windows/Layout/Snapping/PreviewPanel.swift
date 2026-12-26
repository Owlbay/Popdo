import AppKit
import Contracts
import Look
import Words

/// 落点框的那扇窗：不激活、不接鼠标、不进截图。用到时才建，之后反复用同一扇。
@MainActor final class PreviewPresenter: PreviewPresenting {
    private var panel: NSPanel?

    func show(_ rect: CGRect, below window: ScreenTarget.Window?) {
        let panel = panel ?? make()
        self.panel = panel
        let height = NSScreen.screens.first?.frame.height ?? 0
        panel.setFrame(Display.flipped(LandingView.frame(for: rect), mainHeight: height), display: true)
        // 排在被拖的那扇窗后面，不挡住它。
        if let window { panel.order(.below, relativeTo: Int(window.number)) } else { panel.orderFrontRegardless() }
    }
    func hide() { panel?.orderOut(nil) }
    func close() { panel?.close(); panel = nil }

    private func make() -> NSPanel {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.contentView = LandingView()
        panel.title = tr("窗口落点")
        panel.isOpaque = false; panel.backgroundColor = .clear; panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false; panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
        panel.sharingType = .none
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .transient]
        return panel
    }
}

/// 品牌黄的框加半透明填充；里外各一圈深色细线，在什么壁纸上都看得见。
final class LandingView: NSView {
    /// 框比窗口的落点每边缩进 5 点，外面再留 1 点画细线。
    static func frame(for landing: CGRect) -> CGRect { landing.insetBy(dx: 4, dy: 4) }

    override var isOpaque: Bool { false }
    override func draw(_ dirtyRect: NSRect) {
        func stroke(_ rect: CGRect, _ radius: CGFloat, _ width: CGFloat, _ color: NSColor) {
            let path = NSBezierPath(roundedRect: rect.insetBy(dx: width / 2, dy: width / 2), xRadius: radius - width / 2, yRadius: radius - width / 2)
            path.lineWidth = width
            color.setStroke(); path.stroke()
        }
        let box = bounds.insetBy(dx: 1, dy: 1), inner = box.insetBy(dx: 4, dy: 4)
        NSColor.brandYellow.withAlphaComponent(0.18).setFill()
        NSBezierPath(roundedRect: inner, xRadius: 8, yRadius: 8).fill()
        stroke(bounds, 13, 1, .brandInk.withAlphaComponent(0.55))
        stroke(box, 12, 4, .brandYellow)
        stroke(inner, 8, 1, .brandInk.withAlphaComponent(0.35))
    }
}
