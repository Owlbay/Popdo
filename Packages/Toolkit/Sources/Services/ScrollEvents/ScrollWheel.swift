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

    /// 该不该管这一格；不该管的一个字段都不动，原样放行（规格第 2 节第 2 至 4 条）。
    static func isOurs(_ event: some ScrollFields) -> Bool {
        // 自己发的。
        if event.getIntegerValueField(.eventSourceUserData) == mark || event.getIntegerValueField(.eventSourceUnixProcessID) == Int64(getpid()) { return false }
        // 触控板、妙控鼠标、别的软件平滑过的、自带平滑的驱动。
        if event.getIntegerValueField(.scrollWheelEventScrollPhase) != 0 || event.getIntegerValueField(.scrollWheelEventMomentumPhase) != 0
            || event.getIntegerValueField(.scrollWheelEventIsContinuous) != 0 { return false }
        return !ScrollDeltas(event).isZero
    }
    /// 三组字段一起取反，写完读回。
    /// - Returns: 假是读回对不上，六个值已经写回原样。
    static func flip(_ event: some ScrollFields, _ axes: ScrollAxes) -> Bool {
        let old = ScrollDeltas(event), new = old.flipped(axes)
        new.write(to: event)
        if ScrollDeltas(event) == new { return true }
        old.write(to: event)
        return false
    }
    static func sample(_ event: CGEvent) -> ScrollSample {
        let deltas = ScrollDeltas(event), flags = event.flags
        var modifiers: ScrollModifiers = []
        if flags.contains(.maskShift) { modifiers.insert(.shift) }
        if flags.contains(.maskControl) { modifiers.insert(.control) }
        if flags.contains(.maskAlternate) { modifiers.insert(.option) }
        if flags.contains(.maskCommand) { modifiers.insert(.command) }
        return ScrollSample(pixels: ScrollVector(vertical: Double(deltas.pixels.vertical), horizontal: Double(deltas.pixels.horizontal)),
                            lines: ScrollVector(vertical: Double(deltas.lines.vertical), horizontal: Double(deltas.lines.horizontal)),
                            seconds: Double(event.timestamp) / 1e9, modifiers: modifiers,
                            // 只有编号。编号对应哪个应用要查快照，由 T06 接上，在那之前都算没查到。
                            target: ScrollTarget(pid: Int32(truncatingIfNeeded: event.getIntegerValueField(.eventTargetUnixProcessID))))
    }
    /// 在内存里造一条普通滚轮的事件，不投递。来源不算自己，才像用户拨的。
    static func make(lines: (vertical: Int32, horizontal: Int32), target: Int32 = 0) -> CGEvent? {
        let event = CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 2, wheel1: lines.vertical, wheel2: lines.horizontal, wheel3: 0)
        event?.setIntegerValueField(.eventSourceUnixProcessID, value: 0)
        event?.setIntegerValueField(.eventTargetUnixProcessID, value: Int64(target))
        return event
    }
}
