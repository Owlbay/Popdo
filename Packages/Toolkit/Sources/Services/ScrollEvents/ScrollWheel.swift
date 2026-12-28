import CoreGraphics
import Foundation

/// 读写一条滚动事件的几个字段。测试换成会出错的，才试得到「读回不对」。
protocol ScrollFields: AnyObject {
    func getIntegerValueField(_ field: CGEventField) -> Int64
    func getDoubleValueField(_ field: CGEventField) -> Double
    func setIntegerValueField(_ field: CGEventField, value: Int64)
    func setDoubleValueField(_ field: CGEventField, value: Double)
}
extension CGEvent: ScrollFields {}

/// 一条滚动事件里的六个位移：行、像素、定点，各有竖、横。
struct ScrollDeltas: Equatable {
    var lines: (vertical: Int64, horizontal: Int64), pixels: (vertical: Int64, horizontal: Int64), fixed: (vertical: Double, horizontal: Double)
    static func == (a: Self, b: Self) -> Bool { a.lines == b.lines && a.pixels == b.pixels && a.fixed == b.fixed }

    init(_ event: some ScrollFields) {
        lines = (event.getIntegerValueField(.scrollWheelEventDeltaAxis1), event.getIntegerValueField(.scrollWheelEventDeltaAxis2))
        pixels = (event.getIntegerValueField(.scrollWheelEventPointDeltaAxis1), event.getIntegerValueField(.scrollWheelEventPointDeltaAxis2))
        fixed = (event.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1), event.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis2))
    }
    init(lines: (vertical: Int64, horizontal: Int64), pixels: (vertical: Int64, horizontal: Int64), fixed: (vertical: Double, horizontal: Double)) {
        self.lines = lines; self.pixels = pixels; self.fixed = fixed
    }
    var isZero: Bool { lines == (0, 0) && pixels == (0, 0) && fixed == (0, 0) }
    func flipped(_ axes: ScrollAxes) -> Self {
        var new = self
        if axes.contains(.vertical) { new.lines.vertical.negate(); new.pixels.vertical.negate(); new.fixed.vertical.negate() }
        if axes.contains(.horizontal) { new.lines.horizontal.negate(); new.pixels.horizontal.negate(); new.fixed.horizontal.negate() }
        return new
    }
    /// 次序不能换：写行会让系统重算另外两组，写像素、定点不会。
    func write(to event: some ScrollFields) {
        event.setIntegerValueField(.scrollWheelEventDeltaAxis1, value: lines.vertical)
        event.setIntegerValueField(.scrollWheelEventDeltaAxis2, value: lines.horizontal)
        event.setIntegerValueField(.scrollWheelEventPointDeltaAxis1, value: pixels.vertical)
        event.setIntegerValueField(.scrollWheelEventPointDeltaAxis2, value: pixels.horizontal)
        event.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1, value: fixed.vertical)
        event.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis2, value: fixed.horizontal)
    }
}

enum ScrollWheel {
    /// 自己发的事件都写着它（`eventSourceUserData`）。
    static let mark: Int64 = 0x504F_5044_4F57_484C
    /// 探针写的是另一个，见 `makeProbe`。
    static let probeMark: Int64 = 0x504F_5044_4F50_5242

    /// 一条滚动是哪一种，先中先算（规格第 2 节第 2 至 4 条）。只有 `notch` 归我们管，其余一个字段都不动，原样放行。
    enum Kind {
        /// 核对投递用的探针。唯一收到就吞掉的。
        case probe
        /// 带着自己的标记。
        case marked
        /// 自己发的，标记没了。
        case own
        /// 触控板、妙控鼠标的手势。
        case gesture
        /// 惯性、别的软件平滑过的、自带平滑的驱动。
        case foreign
        case empty
        /// 用户拨的一格。
        case notch
    }
    static func kind(of event: some ScrollFields) -> Kind {
        switch event.getIntegerValueField(.eventSourceUserData) {
        case probeMark: return .probe
        case mark: return .marked
        default: break
        }
        if event.getIntegerValueField(.eventSourceUnixProcessID) == Int64(getpid()) { return .own }
        if event.getIntegerValueField(.scrollWheelEventScrollPhase) != 0 { return .gesture }
        if event.getIntegerValueField(.scrollWheelEventMomentumPhase) != 0 || event.getIntegerValueField(.scrollWheelEventIsContinuous) != 0 { return .foreign }
        return ScrollDeltas(event).isZero ? .empty : .notch
    }

    // MARK: 标记与小步

    /// 由一条事件做出带自己标记的另一条。做不出来为 nil；做出来的也不一定写上了，要读回才知道。
    typealias Marking = @Sendable (CGEvent) -> CGEvent?
    /// 依次试：直接写；换成自己的来源；用自己的来源新建一条。别的程序写过这个字段后，再写可能不生效而且不报错。
    static let markings: [Marking] = [
        { event in
            let new = event.copy()
            new?.setIntegerValueField(.eventSourceUserData, value: mark)
            return new
        },
        { event in
            guard let source = source(mark), let new = event.copy() else { return nil }
            new.setSource(source)
            return new
        },
        { event in
            guard let source = source(mark), let new = CGEvent(scrollWheelEvent2Source: source, units: .pixel, wheelCount: 2, wheel1: 0, wheel2: 0, wheel3: 0) else { return nil }
            new.location = event.location
            new.flags = event.flags
            new.timestamp = event.timestamp
            new.setIntegerValueField(.eventTargetUnixProcessID, value: event.getIntegerValueField(.eventTargetUnixProcessID))
            ScrollDeltas(event).write(to: new)
            return new
        },
    ]
    /// 预先带着标记的来源。发它的事件时，不让系统压住用户自己的键鼠。
    private static func source(_ mark: Int64) -> CGEventSource? {
        let source = CGEventSource(stateID: .privateState)
        source?.userData = mark
        source?.localEventsSuppressionInterval = 0
        return source
    }
    /// - Parameter fill: 写上标记以后再改什么，没改成返回假。改完才读回，读回对得上的才给出去。
    static func marked(_ event: CGEvent, by markings: [Marking], fill: (CGEvent) -> Bool = { clearTotals($0) }) -> CGEvent? {
        for marking in markings {
            guard let new = marking(event), fill(new) else { continue }
            if new.getIntegerValueField(.eventSourceUserData) == mark { return new }
        }
        return nil
    }
    /// 一个小步：样本的副本换上这一帧的位移，标为连续滚动，不装成触控板。位置与修饰键同样本。
    /// - Parameter time: 开机以来的纳秒。
    static func step(from sample: CGEvent, _ deltas: ScrollDeltas, at time: UInt64, by markings: [Marking]) -> CGEvent? {
        marked(sample, by: markings) { step in
            step.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
            step.setIntegerValueField(.scrollWheelEventScrollPhase, value: 0)
            step.setIntegerValueField(.scrollWheelEventMomentumPhase, value: 0)
            deltas.write(to: step)
            step.timestamp = time
            return clearTotals(step)
        }
    }
    /// 加速后与原始位移。它们是整格的值，一格分成几十步时留着会被重复算几十次。
    static let totals: [CGEventField] = [.scrollWheelEventAcceleratedDeltaAxis1, .scrollWheelEventAcceleratedDeltaAxis2, .scrollWheelEventRawDeltaAxis1, .scrollWheelEventRawDeltaAxis2]
    /// 把上面四个写成 0。只能按小数读写：按整数写不生效也不报错，读到的总是 0。
    /// - Returns: 假是没写上，或者六个位移被带着改掉了。
    static func clearTotals(_ event: some ScrollFields) -> Bool {
        let old = ScrollDeltas(event)
        for field in totals { event.setDoubleValueField(field, value: 0) }
        return totals.allSatisfy { event.getDoubleValueField($0) == 0 } && ScrollDeltas(event) == old
    }

    // MARK: 探针

    /// 投给自己的进程，只为看它绕不绕得回自己的拦截器：自己的来源，竖向 1 像素。
    @Sendable static func makeProbe() -> CGEvent? {
        source(probeMark).flatMap { CGEvent(scrollWheelEvent2Source: $0, units: .pixel, wheelCount: 1, wheel1: 1, wheel2: 0, wheel3: 0) }
    }
    /// - Returns: 没做出来，或标记没写上时为 nil。
    static func probe(by make: () -> CGEvent?, at time: UInt64) -> CGEvent? {
        guard let probe = make() else { return nil }
        probe.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
        probe.timestamp = time
        return kind(of: probe) == .probe ? probe : nil
    }

    // MARK: 一格

    /// 三组字段一起取反，写完读回。
    /// - Returns: 假是读回对不上，六个值已经写回原样。
    static func flip(_ event: some ScrollFields, _ axes: ScrollAxes) -> Bool {
        let old = ScrollDeltas(event), new = old.flipped(axes)
        new.write(to: event)
        if ScrollDeltas(event) == new { return true }
        old.write(to: event)
        return false
    }
    /// 系统已经定好给哪个进程。
    static func pid(of event: CGEvent) -> Int32 { Int32(truncatingIfNeeded: event.getIntegerValueField(.eventTargetUnixProcessID)) }
    static func sample(_ event: CGEvent, for target: ScrollTarget) -> ScrollSample {
        let deltas = ScrollDeltas(event), flags = event.flags
        var modifiers: ScrollModifiers = []
        if flags.contains(.maskShift) { modifiers.insert(.shift) }
        if flags.contains(.maskControl) { modifiers.insert(.control) }
        if flags.contains(.maskAlternate) { modifiers.insert(.option) }
        if flags.contains(.maskCommand) { modifiers.insert(.command) }
        return ScrollSample(pixels: ScrollVector(vertical: Double(deltas.pixels.vertical), horizontal: Double(deltas.pixels.horizontal)),
                            lines: ScrollVector(vertical: Double(deltas.lines.vertical), horizontal: Double(deltas.lines.horizontal)),
                            seconds: Double(event.timestamp) / 1e9, modifiers: modifiers, target: target)
    }
    /// 在内存里造一条普通滚轮的事件，不投递。来源不算自己，才像用户拨的。
    static func make(lines: (vertical: Int32, horizontal: Int32), target: Int32 = 0) -> CGEvent? {
        let event = CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 2, wheel1: lines.vertical, wheel2: lines.horizontal, wheel3: 0)
        event?.setIntegerValueField(.eventSourceUnixProcessID, value: 0)
        event?.setIntegerValueField(.eventTargetUnixProcessID, value: Int64(target))
        return event
    }
}
