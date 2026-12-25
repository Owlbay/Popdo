import AppKit
import Look
import Words

/// 倒计时小窗。放在屏幕下方，把上方留给用户展开菜单。
/// 一开始就能收键盘，按 Esc 即可取消；用户去点别的应用后仍可点按钮取消。
final class CountdownPanel: NSPanel {
    private let ring = CountdownRing()
    private let onCancel: () -> Void
    /// 从几秒开始数，由第一次 `show` 定。
    private var total: Int?
    /// 让旁白读出来。
    lazy var announce: (String) -> Void = { [unowned self] text in
        NSAccessibility.post(element: self, notification: .announcementRequested,
                             userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.high.rawValue])
    }

    init(on screen: CGRect, onCancel: @escaping () -> Void) {
        self.onCancel = onCancel
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        title = tr("截图倒计时")
        level = .popUpMenu
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        hasShadow = false
        isOpaque = false
        backgroundColor = .clear
        animationBehavior = .none
        allowsToolTipsWhenApplicationIsInactive = true

        let plate = FloatingPlate(radius: 28), cancel = FloatingBarButton(tr("取消截图"), symbol: "xmark", key: "Esc", run: onCancel)
        let room = NSView(), margin = NSEdgeInsets(top: 20, left: 28, bottom: 36, right: 28)   // 给阴影留的地方
        for view in [ring, cancel] { view.translatesAutoresizingMaskIntoConstraints = false; plate.addSubview(view) }
        plate.translatesAutoresizingMaskIntoConstraints = false
        room.addSubview(plate)
        NSLayoutConstraint.activate([
            plate.heightAnchor.constraint(equalToConstant: 56),
            ring.leadingAnchor.constraint(equalTo: plate.leadingAnchor, constant: 8), ring.centerYAnchor.constraint(equalTo: plate.centerYAnchor),
            cancel.leadingAnchor.constraint(equalTo: ring.trailingAnchor, constant: 6), cancel.centerYAnchor.constraint(equalTo: plate.centerYAnchor),
            plate.trailingAnchor.constraint(equalTo: cancel.trailingAnchor, constant: 10),
            plate.leadingAnchor.constraint(equalTo: room.leadingAnchor, constant: margin.left), room.trailingAnchor.constraint(equalTo: plate.trailingAnchor, constant: margin.right),
            plate.topAnchor.constraint(equalTo: room.topAnchor, constant: margin.top), room.bottomAnchor.constraint(equalTo: plate.bottomAnchor, constant: margin.bottom),
        ])
        contentView = room
        setContentSize(room.fittingSize)
        setFrameOrigin(CGPoint(x: (screen.midX - frame.width / 2).rounded(), y: (screen.minY + screen.height * 0.12 - margin.bottom).rounded()))
    }
    override var canBecomeKey: Bool { true }
    static func text(_ seconds: Int) -> String { tr("\(seconds) 秒后截图") }

    func show(_ seconds: Int) {
        ring.show(seconds, of: total ?? seconds)
        if !isVisible { makeKeyAndOrderFront(nil) }
        announce(total == nil ? Self.text(seconds) : "\(seconds)")
        if total == nil { total = seconds }
    }
    override func keyDown(with event: NSEvent) { if event.keyCode == 53 { onCancel() } else { super.keyDown(with: event) } }
    override func cancelOperation(_ sender: Any?) { onCancel() }
}

/// 剩下的时间：一圈越走越短的弧，中间是秒数。
private final class CountdownRing: NSView {
    private let track = CAShapeLayer(), rest = CAShapeLayer(), number = NSTextField(labelWithString: "")
    init() {
        super.init(frame: CGRect(x: 0, y: 0, width: 42, height: 42))
        wantsLayer = true
        let circle = CGMutablePath()   // 从正上方起顺时针
        circle.addArc(center: CGPoint(x: 21, y: 21), radius: 18, startAngle: .pi / 2, endAngle: -.pi * 3 / 2, clockwise: true)
        for part in [track, rest] {
            part.frame = bounds
            part.path = circle
            part.fillColor = nil
            part.lineWidth = 4
            layer?.addSublayer(part)
        }
        rest.lineCap = .round
        rest.strokeColor = NSColor.brandYellow.cgColor
        number.font = .monospacedDigitSystemFont(ofSize: 18, weight: .semibold)
        number.translatesAutoresizingMaskIntoConstraints = false
        number.cell?.setAccessibilityElement(false)
        addSubview(number)
        NSLayoutConstraint.activate([widthAnchor.constraint(equalToConstant: 42), heightAnchor.constraint(equalToConstant: 42),
                                     number.centerXAnchor.constraint(equalTo: centerXAnchor), number.centerYAnchor.constraint(equalTo: centerYAnchor)])
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        for part in [track, rest] { part.contentsScale = window?.backingScaleFactor ?? 2 }
    }
    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() { track.strokeColor = NSColor.quaternaryLabelColor.cgColor }

    func show(_ seconds: Int, of total: Int) {
        number.stringValue = "\(seconds)"
        setAccessibilityValue(CountdownPanel.text(seconds))
        let now = CGFloat(seconds) / CGFloat(total), next = CGFloat(seconds - 1) / CGFloat(total)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        rest.strokeEnd = now
        CATransaction.commit()
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        let run = CABasicAnimation(keyPath: "strokeEnd")
        run.fromValue = now; run.toValue = next
        run.duration = 1
        run.fillMode = .forwards; run.isRemovedOnCompletion = false   // 下一秒的数字晚一点到时停在那里，不跳回去
        rest.add(run, forKey: "rest")
    }
}
