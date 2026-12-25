import AppKit
import Look
import Words

/// 倒计时：剩下的时间、「立即开始」、取消。放在目标正中，取景框与压暗都还在。
final class CountPill: FloatingPlate {
    private let ring = CountRing()
    init(skip: @escaping () -> Void, cancel: @escaping () -> Void) {
        super.init(radius: 28)
        let start = FloatingBarButton(tr("立即开始"), isPrimary: false, height: 28, run: skip), cancel = FloatingBarButton(tr("取消"), symbol: "xmark", key: "Esc", run: cancel)
        start.identifier = .init("skip"); cancel.identifier = .init("cancel")
        for view in [ring, start, cancel] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
            view.centerYAnchor.constraint(equalTo: centerYAnchor).isActive = true
        }
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 56),
            ring.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            start.leadingAnchor.constraint(equalTo: ring.trailingAnchor, constant: 12),
            cancel.leadingAnchor.constraint(equalTo: start.trailingAnchor, constant: 6),
            trailingAnchor.constraint(equalTo: cancel.trailingAnchor, constant: 10),
        ])
    }
    static func text(_ seconds: Int) -> String { tr("\(seconds) 秒后录制") }
    func show(_ seconds: Int, of total: Int) { ring.show(seconds, of: total) }
}

/// 一圈越走越短的弧，中间是秒数。
private final class CountRing: NSView {
    private let track = CAShapeLayer(), rest = CAShapeLayer(), number = NSTextField(labelWithString: "")
    private var shown: Int?
    init() {
        super.init(frame: CGRect(x: 0, y: 0, width: 42, height: 42))
        wantsLayer = true
        let circle = CGMutablePath()   // 从正上方起顺时针
        circle.addArc(center: CGPoint(x: 21, y: 21), radius: 18, startAngle: .pi / 2, endAngle: -.pi * 3 / 2, clockwise: true)
        for part in [track, rest] {
            part.frame = bounds; part.path = circle; part.fillColor = nil; part.lineWidth = 4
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
        setAccessibilityElement(true); setAccessibilityRole(.staticText)
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        for part in [track, rest] { part.contentsScale = window?.backingScaleFactor ?? 2 }
    }
    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() { track.strokeColor = NSColor.quaternaryLabelColor.cgColor }

    func show(_ seconds: Int, of total: Int) {
        guard seconds != shown else { return }
        shown = seconds
        number.stringValue = "\(seconds)"
        setAccessibilityValue(CountPill.text(seconds))
        let now = CGFloat(seconds) / CGFloat(total), next = CGFloat(seconds - 1) / CGFloat(total)
        CATransaction.begin(); CATransaction.setDisableActions(true); rest.strokeEnd = now; CATransaction.commit()
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        let run = CABasicAnimation(keyPath: "strokeEnd")
        run.fromValue = now; run.toValue = next; run.duration = 1
        run.fillMode = .forwards; run.isRemovedOnCompletion = false   // 下一秒的数字晚一点到时停在那里，不跳回去
        rest.add(run, forKey: "rest")
    }
}
