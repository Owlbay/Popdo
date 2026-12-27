import AppKit
import Look
import Words

/// 贴图的子窗口：跟着贴图移动、升降层级、收起，但不随它变淡。各处按类型数贴图，所以不能是 `PinPanel`。
class PinSidePanel: NSPanel {
    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        canHide = false
        isOpaque = false; backgroundColor = .clear
        animationBehavior = .none
        allowsToolTipsWhenApplicationIsInactive = true   // 用贴图时本应用不在前台
    }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
    func attach(to pin: PinPanel) {
        guard parent !== pin else { return }
        parent?.removeChildWindow(self)
        pin.addChildWindow(self, ordered: .above)
    }
    func detach() {
        parent?.removeChildWindow(self)
        orderOut(nil)
    }
}

/// 贴图上的标记：键盘选中框、穿透的虚线框、「取消穿透」按钮。框不收鼠标，按钮收，所以分在两扇窗口里。
@MainActor final class PinMarks {
    private var frame: PinSidePanel?, exit: PinSidePanel?
    private let outline = PinOutline()

    /// - Parameter area: 贴图所在屏幕的可见区域。
    func update(on pin: PinPanel, isFocused: Bool, isThrough: Bool, in area: CGRect) {
        if isFocused || isThrough {
            let frame = frame ?? {
                let panel = PinSidePanel()
                panel.ignoresMouseEvents = true
                panel.contentView = outline
                return panel
            }()
            self.frame = frame
            outline.isFocused = isFocused; outline.isThrough = isThrough
            frame.setFrame(pin.frame, display: true)
            frame.attach(to: pin)
        } else { frame?.detach() }
        if isThrough {
            let exit = exit ?? {
                let button = FloatingBarButton(tr("取消穿透"), symbol: PinMarks.throughSymbol) { [weak pin] in pin?.onExitThrough() }
                button.isOn = true   // 只要它的强调色底；它不是开关，旁白不该念开着
                button.cell?.setAccessibilitySubrole(nil); button.cell?.setAccessibilityValue(nil)
                let panel = PinSidePanel()
                panel.title = pin.title
                panel.contentView = button
                panel.ignoresMouseEvents = false
                panel.hasShadow = true
                return panel
            }()
            self.exit = exit
            exit.setFrame(PinLayout.exit(CGSize(width: 36, height: 32), beside: pin.frame, in: area), display: true)
            exit.attach(to: pin)
        } else { exit?.detach() }
    }
    func remove() {
        for panel in [frame, exit] { panel?.detach(); panel?.close() }
        frame = nil; exit = nil
    }
    static let throughSymbol = "cursorarrow.and.square.on.square.dashed"
}

/// 贴着贴图外沿的框。用图层描边：整张画出来的话，每扇窗要另备一份与贴图等大的位图。
private final class PinOutline: NSView {
    var isFocused = false { didSet { needsLayout = true } }
    var isThrough = false { didSet { needsLayout = true } }
    /// 虚线分深浅两层，压在什么颜色上都看得清。
    private let ring = CAShapeLayer(), light = CAShapeLayer(), dark = CAShapeLayer()

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        for (line, width) in [(ring, 3), (light, 1.5), (dark, 1.5)] as [(CAShapeLayer, CGFloat)] {
            line.fillColor = nil; line.lineWidth = width
            layer?.addSublayer(line)
        }
        light.strokeColor = CGColor(gray: 1, alpha: 0.9)
        dark.strokeColor = CGColor(srgbRed: 0x33 / 255, green: 0x36 / 255, blue: 0x3B / 255, alpha: 1)
        dark.lineDashPattern = [4.5, 3]
        setAccessibilityElement(false)
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() { ring.strokeColor = NSColor.controlAccentColor.cgColor }
    override func layout() {
        super.layout()
        CATransaction.begin(); CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        ring.isHidden = !isFocused; light.isHidden = !isThrough; dark.isHidden = !isThrough
        for (line, inset) in [(ring, isThrough ? 1.5 : 0), (light, 0), (dark, 0)] as [(CAShapeLayer, CGFloat)] {
            let rect = bounds.insetBy(dx: inset + line.lineWidth / 2, dy: inset + line.lineWidth / 2)
            let radius = max(0, min(PinLayout.radius - inset - line.lineWidth / 2, rect.width / 2, rect.height / 2))
            line.path = CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
            line.contentsScale = window?.backingScaleFactor ?? 2
        }
    }
}
