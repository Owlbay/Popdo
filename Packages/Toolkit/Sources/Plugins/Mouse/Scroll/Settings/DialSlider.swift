import AppKit
import Look
import SwiftUI
import Words

/// 一根滑块管哪一项设置，和它的手感。
enum ScrollDial: CaseIterable {
    case speed, duration

    var range: ClosedRange<Double> { self == .speed ? MouseScrollSettings.speeds : MouseScrollSettings.durations }
    var usual: Double { self == .speed ? MouseScrollSettings.usualSpeed : MouseScrollSettings.usualDuration }
    /// 键盘按一下走多少。
    var step: Double { self == .speed ? 0.1 : 0.05 }
    var path: WritableKeyPath<MouseScrollSettings, Double> { self == .speed ? \.speed : \.duration }
    var title: String { self == .speed ? tr("速度") : tr("顺滑程度") }
    var low: String { self == .speed ? tr("慢") : tr("干脆") }
    var high: String { self == .speed ? tr("快") : tr("柔和") }
    var identifier: String { self == .speed ? "mouse.speed" : "mouse.duration" }
    /// 旁白在名称后面念的数值。
    func say(_ value: Double) -> String {
        let number = value.formatted(.number.precision(.fractionLength(0...2)).locale(Words.locale))
        return self == .speed ? tr("\(number) 倍") : tr("\(number) 秒")
    }

    /// 拖到默认位置附近（整根的百分之三以内）吸过去。
    func dragged(to raw: Double) -> Double {
        abs(raw - usual) <= (range.upperBound - range.lowerBound) * 0.03 ? usual : fit(raw)
    }
    /// 键盘走一步，不吸。
    func stepped(_ value: Double, by steps: Int) -> Double { fit(value + Double(steps) * step) }
    /// 夹进范围，记到百分位。
    private func fit(_ value: Double) -> Double { (min(max(value, range.lowerBound), range.upperBound) * 100).rounded() / 100 }
}

/// 系统的滑块加一道默认位置的短线。系统滑块的刻度只能均匀分布，所以线自己画。
struct DialControl: View {
    let dial: ScrollDial, value: Double
    let drag: (Double) -> Void, settle: () -> Void, step: (Int) -> Void
    private static let width: CGFloat = 210

    var body: some View {
        let knob = NSSlider().knobThickness, share = (dial.usual - dial.range.lowerBound) / (dial.range.upperBound - dial.range.lowerBound)
        Representation(dial: dial, value: value, drag: drag, settle: settle, step: step)
            .frame(width: Self.width, height: 20)
            .overlay(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 1).fill(.quiet).frame(width: 2, height: 5)
                    .offset(x: knob / 2 + share * (Self.width - knob) - 1, y: 21).accessibilityHidden(true)
            }
    }

    private struct Representation: NSViewRepresentable {
        let dial: ScrollDial, value: Double
        let drag: (Double) -> Void, settle: () -> Void, step: (Int) -> Void

        func makeNSView(context: Context) -> DialSlider { DialSlider() }
        func updateNSView(_ slider: DialSlider, context: Context) {
            slider.drag = drag; slider.settle = settle; slider.step = step
            slider.isEnabled = context.environment.isEnabled
            slider.minValue = dial.range.lowerBound; slider.maxValue = dial.range.upperBound
            if slider.doubleValue != value { slider.doubleValue = value }
            slider.setAccessibilityIdentifier(dial.identifier)
            slider.cell?.setAccessibilityIdentifier(dial.identifier)
            slider.cell?.setAccessibilityLabel(dial.title)
            slider.cell?.setAccessibilityValueDescription(dial.say(value))
        }
    }
}

/// 鼠标拖着时一路报数，松手报一次收尾；键盘与旁白按一下走一步，不经过拖动。
final class DialSlider: NSSlider {
    var drag: (Double) -> Void = { _ in }, settle: () -> Void = {}, step: (Int) -> Void = { _ in }
    private var isTracking = false

    override class var cellClass: AnyClass? { get { Cell.self } set {} }
    init() {
        super.init(frame: .zero)
        isContinuous = true
        target = self; action = #selector(moved)
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
    /// 不依赖系统的「键盘导航」设置，Tab 就能到。
    override var acceptsFirstResponder: Bool { isEnabled }
    override var canBecomeKeyView: Bool { isEnabled && window != nil && !isHiddenOrHasHiddenAncestor }

    @objc private func moved() {
        drag(doubleValue)
        if !isTracking { settle() }   // 不是拖出来的改动，当场收尾
    }
    /// 一次拖动。
    func track(_ body: () -> Void) {
        isTracking = true
        body()
        isTracking = false
        settle()
    }
    override func mouseDown(with event: NSEvent) { track { super.mouseDown(with: event) } }
    override func keyDown(with event: NSEvent) {
        switch event.specialKey {
        case .leftArrow?, .downArrow?: step(-1)
        case .rightArrow?, .upArrow?: step(1)
        default: super.keyDown(with: event)
        }
    }

    final class Cell: NSSliderCell {
        override func accessibilityPerformIncrement() -> Bool { nudge(1) }
        override func accessibilityPerformDecrement() -> Bool { nudge(-1) }
        private func nudge(_ steps: Int) -> Bool {
            guard isEnabled, let slider = controlView as? DialSlider else { return false }
            slider.step(steps)
            return true
        }
    }
}
