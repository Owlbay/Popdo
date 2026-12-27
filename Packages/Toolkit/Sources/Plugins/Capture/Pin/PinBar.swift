import AppKit
import Look
import Words

/// 贴图旁的工具条，调不透明度时换成滑杆。全组件只有一扇，跟着正在用的那张贴图走。
final class PinBar: PinSidePanel {
    private(set) weak var pin: PinPanel?
    /// 正在调不透明度。只有这时才接收按键。
    private(set) var isTuning = false
    /// 打开滑杆前键盘在贴图上，收起时要还回去。
    private(set) var cameFromPin = false
    /// 指针进来或离开。
    var onHover: (_ isInside: Bool) -> Void = { _ in }
    /// 滑杆该收起了。isDone：用户点了勾或按了 Esc；否则是点了别处。
    var onEnd: (_ isDone: Bool) -> Void = { _ in }

    override init() {
        super.init()
        let room = Room()
        room.onHover = { [weak self] in self?.onHover($0) }
        contentView = room
        hasShadow = true
    }
    override var canBecomeKey: Bool { isTuning }
    override func resignKey() { super.resignKey(); if isTuning { onEnd(false) } }
    override func cancelOperation(_ sender: Any?) { onEnd(true) }
    override func keyDown(with event: NSEvent) { if event.keyCode == 53 { onEnd(true) } else { super.keyDown(with: event) } }

    /// 正在处理的是连点的第二下。工具条点过还在原处，连点「编辑」不该开出两扇窗。
    var isRepeatedClick: Bool { NSApp.currentEvent.map { $0.type == .leftMouseUp && $0.window === self && $0.clickCount > 1 } ?? false }

    /// 按组分段，组间一条竖线。
    func show(_ groups: [[NSView]], on pin: PinPanel) {
        fill(FloatingBar.row(groups.enumerated().flatMap { $0.offset == 0 ? $0.element : [FloatingBarSeparator()] + $0.element }), on: pin)
    }
    func tune(_ pin: PinPanel, change: @escaping (CGFloat) -> Void) {
        cameFromPin = pin.isKeyWindow
        isTuning = true
        let icon = NSImageView(image: NSImage(systemSymbolName: PinBar.opacitySymbol, accessibilityDescription: nil) ?? NSImage())
        icon.symbolConfiguration = .init(pointSize: 14, weight: .regular); icon.contentTintColor = .labelColor
        icon.setAccessibilityElement(false)
        let value = NSTextField(labelWithString: PinBar.percent(pin.alphaValue))
        value.font = .monospacedDigitSystemFont(ofSize: 13, weight: .regular); value.alignment = .right
        value.setAccessibilityElement(false)
        let slider = PinSlider(value: pin.alphaValue) { value.stringValue = PinBar.percent($0); change($0) }
        for (view, width) in [(icon, 18), (slider, 180), (value, 36)] as [(NSView, CGFloat)] { view.widthAnchor.constraint(equalToConstant: width).isActive = true }
        let row = FloatingBar.row([icon, slider, value, FloatingBarSeparator(), FloatingBarButton(tr("完成"), symbol: "checkmark", key: "Esc") { [weak self] in self?.onEnd(true) }])
        row.edgeInsets = NSEdgeInsets(top: 0, left: 8, bottom: 0, right: 0)
        row.setCustomSpacing(12, after: icon); row.setCustomSpacing(12, after: slider); row.setCustomSpacing(8, after: value)
        fill(row, on: pin)
        makeKey()
        if cameFromPin { makeFirstResponder(slider) }
    }
    func place(in area: CGRect) {
        guard let pin else { return }
        setFrameOrigin(PinLayout.bar(frame.size, beside: pin.frame, in: area, isThrough: pin.isThrough).origin)
    }
    /// 正拿着键盘时交还，不落到别的贴图上。
    func hide() {
        isTuning = false; pin = nil
        if parent != nil || isVisible { PinPanel.yielding(detach) }
    }

    private func fill(_ row: NSView, on pin: PinPanel) {
        self.pin = pin
        title = pin.title
        let plate = Plate(row)
        plate.translatesAutoresizingMaskIntoConstraints = false
        let size = plate.fittingSize, room = contentView!
        room.subviews = []
        setContentSize(size)
        room.addSubview(plate)
        NSLayoutConstraint.activate([plate.leadingAnchor.constraint(equalTo: room.leadingAnchor), plate.trailingAnchor.constraint(equalTo: room.trailingAnchor),
                                     plate.topAnchor.constraint(equalTo: room.topAnchor), plate.bottomAnchor.constraint(equalTo: room.bottomAnchor)])
        place(in: pin.area)
        attach(to: pin)
        invalidateShadow()
    }
    static let opacitySymbol = "circle.righthalf.filled"
    static func percent(_ value: CGFloat) -> String { "\(Int((value * 100).rounded()))%" }

    /// 窗口与底板一样大，阴影交给系统：自己画要在窗口里留白，留白会挡住后面贴图的点击。
    private final class Plate: FloatingBar {
        override func updateLayer() { super.updateLayer(); layer?.shadowOpacity = 0 }
    }
    private final class Room: NSView {
        var onHover: (Bool) -> Void = { _ in }
        init() {
            super.init(frame: .zero)
            addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
        }
        @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
        override func mouseEntered(with event: NSEvent) { onHover(true) }
        override func mouseExited(with event: NSEvent) { onHover(false) }
    }
}

/// 20–100%，拖动即时生效。
private final class PinSlider: NSSlider {
    private let change: (CGFloat) -> Void
    init(value: CGFloat, change: @escaping (CGFloat) -> Void) {
        self.change = change
        super.init(frame: .zero)
        minValue = 20; maxValue = 100
        doubleValue = value * 100
        isContinuous = true
        target = self; action = #selector(moved)
        setAccessibilityLabel(tr("不透明度"))
        cell?.setAccessibilityLabel(tr("不透明度"))
        cell?.setAccessibilityValueDescription(PinBar.percent(value))
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
    @objc private func moved() {
        let value = doubleValue.rounded() / 100
        cell?.setAccessibilityValueDescription(PinBar.percent(value))
        change(value)
    }
}
