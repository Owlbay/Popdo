import CoreGraphics
import Foundation
@testable import ScrollEvents
import Synchronization
import Testing
import ToolkitTestSupport

/// 只存六个位移的假事件：写行时像系统那样重算另外两组，还可以让某一格写不进去。
private final class Stubborn: ScrollFields {
    var integers: [CGEventField: Int64] = [:], doubles: [CGEventField: Double] = [:], stuck: CGEventField?, order: [CGEventField] = []
    /// 写加速后的位移时，把像素也带着改了。
    var drags = false
    func getIntegerValueField(_ field: CGEventField) -> Int64 { integers[field] ?? 0 }
    func getDoubleValueField(_ field: CGEventField) -> Double { doubles[field] ?? 0 }
    func setIntegerValueField(_ field: CGEventField, value: Int64) {
        order.append(field)
        // 只挡取反后的值，写回原值时放行。
        if field == stuck, value != -7 { return }
        integers[field] = value
        if field == .scrollWheelEventDeltaAxis1 { integers[.scrollWheelEventPointDeltaAxis1] = value * 8; doubles[.scrollWheelEventFixedPtDeltaAxis1] = Double(value) }
        if field == .scrollWheelEventDeltaAxis2 { integers[.scrollWheelEventPointDeltaAxis2] = value * 8; doubles[.scrollWheelEventFixedPtDeltaAxis2] = Double(value) }
    }
    func setDoubleValueField(_ field: CGEventField, value: Double) {
        order.append(field)
        if field == stuck { return }
        doubles[field] = value
        if drags, field == .scrollWheelEventAcceleratedDeltaAxis1 { integers[.scrollWheelEventPointDeltaAxis1] = 0 }
    }
}

@MainActor @Suite struct 改写与放行 {
    let rig = Rig()

    /// 慢滚头一格的样子：行 1、像素 1、定点约 0.1，三组对不上比例。
    private func slow() throws -> CGEvent {
        let event = try notch(1, -1)
        event.setIntegerValueField(.scrollWheelEventPointDeltaAxis1, value: 1)
        event.setIntegerValueField(.scrollWheelEventPointDeltaAxis2, value: -2)
        event.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1, value: 0.1)
        event.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis2, value: -0.3)
        return event
    }

    @Test func 三组字段两个轴都取反_系统重算过的也是() async throws {
        let (run, port) = try await rig.running(), event = try slow(), old = ScrollDeltas(event)
        // 先证明写行真的会重算，否则下面白测。
        let probe = try slow()
        probe.setIntegerValueField(.scrollWheelEventDeltaAxis1, value: -1)
        #expect(probe.getIntegerValueField(.scrollWheelEventPointDeltaAxis1) != 1)

        #expect(port.scroll(event))
        let new = ScrollDeltas(event)
        #expect(new.lines == (-1, 1) && new.pixels == (-1, 2))
        #expect(new.fixed == (-old.fixed.vertical, -old.fixed.horizontal) && old.fixed.vertical > 0)
        #expect(run.faults == 0)
        run.cancel()
        #expect(await run.finish())
    }
    @Test(arguments: [ScrollAxes.vertical, .horizontal, []]) func 只反一个轴时另一个不动(_ axes: ScrollAxes) async throws {
        let (run, port) = try await rig.running(ScrollPolicy { _ in ScrollDecision(flip: axes) }), event = try slow(), old = ScrollDeltas(event)
        #expect(port.scroll(event))
        #expect(ScrollDeltas(event) == old.flipped(axes))
        #expect((ScrollDeltas(event).lines.vertical == -1) == axes.contains(.vertical) && (ScrollDeltas(event).lines.horizontal == 1) == axes.contains(.horizontal))
        run.cancel()
        #expect(await run.finish())
    }
    /// 定点最小的负数取反后放不下，真的事件也会读回不对。
    @Test func 读回不对时六个值还原_记一次故障() async throws {
        let (run, port) = try await rig.running(), event = try slow()
        event.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1, value: -32768)
        let old = ScrollDeltas(event)
        #expect(port.scroll(event))
        #expect(ScrollDeltas(event) == old && run.faults == 1)
        run.cancel()
        #expect(await run.finish())
    }
    @Test func 行写不进时也还原_写的次序是行像素定点() {
        let event = Stubborn()
        event.integers = [.scrollWheelEventDeltaAxis1: -7, .scrollWheelEventPointDeltaAxis1: 5]
        event.doubles = [.scrollWheelEventFixedPtDeltaAxis1: 0.25]
        let old = ScrollDeltas(event)
        #expect(ScrollWheel.flip(event, .vertical))
        #expect(ScrollDeltas(event) == old.flipped(.vertical))
        #expect(event.order == [.scrollWheelEventDeltaAxis1, .scrollWheelEventDeltaAxis2, .scrollWheelEventPointDeltaAxis1, .scrollWheelEventPointDeltaAxis2,
                                .scrollWheelEventFixedPtDeltaAxis1, .scrollWheelEventFixedPtDeltaAxis2])
        old.write(to: event)
        event.stuck = .scrollWheelEventDeltaAxis1
        #expect(!ScrollWheel.flip(event, .vertical))
        #expect(ScrollDeltas(event) == old)
    }

    @Test func 清四个字段时没写上或带着改了位移都要认得出() {
        func full() -> Stubborn {
            let event = Stubborn()
            event.integers = [.scrollWheelEventDeltaAxis1: 1, .scrollWheelEventPointDeltaAxis1: 5]
            event.doubles = [.scrollWheelEventFixedPtDeltaAxis1: 0.5]
            for field in ScrollWheel.totals { event.doubles[field] = 3 }
            return event
        }
        let good = full(), old = ScrollDeltas(good)
        #expect(ScrollWheel.clearTotals(good) && ScrollDeltas(good) == old && ScrollWheel.totals.allSatisfy { good.doubles[$0] == 0 })
        for field in ScrollWheel.totals { let event = full(); event.stuck = field; #expect(!ScrollWheel.clearTotals(event)) }
        let dragged = full()
        dragged.drags = true
        #expect(!ScrollWheel.clearTotals(dragged))
    }

    @Test(arguments: ["触控板", "惯性", "连续", "零位移", "自己的标记", "自己发的"]) func 不该管的一个字段都没动(_ kind: String) async throws {
        let asked = Atomic(0)
        let (run, port) = try await rig.running(ScrollPolicy { _ in asked.wrappingAdd(1, ordering: .relaxed); return ScrollDecision(flip: [.vertical, .horizontal]) })
        let event = kind == "零位移" ? try notch(0, 0) : try slow()
        switch kind {
        case "触控板": event.setIntegerValueField(.scrollWheelEventScrollPhase, value: 2)
        case "惯性": event.setIntegerValueField(.scrollWheelEventMomentumPhase, value: 2)
        case "连续": event.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
        case "自己的标记": event.setIntegerValueField(.eventSourceUserData, value: ScrollWheel.mark)
        case "自己发的": event.setIntegerValueField(.eventSourceUnixProcessID, value: Int64(getpid()))
        default: break
        }
        // 事件的全部内容，不只六个位移。
        let before = try #require(event.data) as Data
        #expect(port.scroll(event))
        #expect(try #require(event.data) as Data == before)
        #expect(asked.load(ordering: .relaxed) == 0)
        // 同一个会话里普通的一格照样改，证明不是整个没在处理。
        let normal = try slow()
        #expect(port.scroll(normal))
        #expect(ScrollDeltas(normal).lines == (-1, 1) && asked.load(ordering: .relaxed) == 1)
        run.cancel()
        #expect(await run.finish())
    }

    @Test func 组件看到的样本() async throws {
        let seen = Mutex<ScrollSample?>(nil)
        let (run, port) = try await rig.running(ScrollPolicy { sample in seen.withLock { $0 = sample }; return ScrollDecision(animate: true) }), event = try slow()
        event.flags = [.maskCommand, .maskShift]
        event.timestamp = 2_500_000_000
        let old = ScrollDeltas(event)
        #expect(port.scroll(event))
        #expect(seen.withLock { $0 } == ScrollSample(pixels: ScrollVector(vertical: 1, horizontal: -2), lines: ScrollVector(vertical: 1, horizontal: -1), seconds: 2.5,
                                                     modifiers: [.command, .shift], target: ScrollTarget(pid: 42)))
        // 要平滑而还没有平滑：原样放行，不吞。
        #expect(ScrollDeltas(event) == old)
        run.cancel()
        #expect(await run.finish())
    }
    @Test func 换规则后下一格起生效() async throws {
        let (run, port) = try await rig.running()
        run.update(ScrollPolicy { _ in ScrollDecision() })
        run.update(ScrollPolicy { _ in ScrollDecision(flip: .horizontal) })
        let event = try notch()
        #expect(port.scroll(event))
        #expect(ScrollDeltas(event).lines == (3, 1))
        run.update(.flip)
        let next = try notch()
        #expect(port.scroll(next))
        #expect(ScrollDeltas(next).lines == (-3, 1))
        run.cancel()
        #expect(await run.finish())
    }

    @Test func 耗时进固定的格子() {
        let timings = ScrollTimings()
        #expect(timings.count == 0 && timings.quantile(0.99) == 0)
        for _ in 0..<99 { timings.record(300_000) }
        timings.record(21_000_000)
        #expect(timings.count == 100 && timings.quantile(0.99) == 300_000 && timings.quantile(1) == 21_000_000 && timings.longest == 21_000_000)
        // 恰好在线上的算没超过。
        for limit: UInt64 in [1_000_000, 5_000_000, 20_000_000] {
            let timings = ScrollTimings()
            timings.record(limit); timings.record(50_000_000)
            #expect(timings.quantile(0.5) == limit)
            timings.record(limit + 1); timings.record(limit + 1)
            #expect(timings.quantile(0.75) > limit)
        }
    }
    @Test func 每次回调都计时() async throws {
        let time = rig.time, (run, port) = try await rig.running(ScrollPolicy { _ in time.pass(7); return ScrollDecision() })
        #expect(port.scroll(try notch()))
        #expect(run.timings.count == 1 && run.timings.longest == 7_000_000)
        run.cancel()
        #expect(await run.finish())
    }
}
