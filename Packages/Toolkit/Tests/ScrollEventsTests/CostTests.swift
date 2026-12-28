import Foundation
@testable import ScrollEvents
import Testing
import ToolkitTestSupport

/// 回调单次耗时的微基准（规格第 11 节：P99 不超过 1 毫秒）。端口是替身，事件只在内存里；时刻用系统的，读的就是服务自己记的直方图。
/// 这里只守上限的一半，具体数字打印出来看，不写成随机器波动的断言。判定用的是和组件同样形状的替身：查排除名单、看修饰键。
@Suite struct 回调耗时 {
    static let notches = 100_000, limit: UInt64 = 500_000

    @Test(arguments: [false, true]) func 喂十万格_P99在上限一半以内(_ animate: Bool) async throws {
        let rig = Rig(), excluded: Set<String> = ["test.excluded"]
        let policy = ScrollPolicy(glide: Half()) { sample in
            guard !excluded.contains(sample.target.bundleID ?? "") else { return ScrollDecision() }
            return ScrollDecision(flip: [.vertical, .horizontal], animate: animate && sample.modifiers.isDisjoint(with: [.command, .control]))
        }
        await rig.apps.set([RunningApp(pid: 42, bundleID: "test.a", path: nil)])
        let kit = ScrollKit(taps: rig.taps, trust: rig.trust, time: SystemTime(), apps: rig.apps, clocks: rig.clocks, poster: rig.poster,
                            alarms: rig.alarms, markings: ScrollWheel.markings, pace: nil)
        let run = await ScrollRun(policy, owner: rig.ledger.host, kit: kit, onChange: { _ in }) { _ in }
        await run.open()
        try #require(await eventually { run.state == .running && run.isIdle && rig.clocks.all.last?.now.loop != nil })
        let port = try #require(rig.taps.ports.last), event = tick()
        if animate {
            // 先滚一格让时钟来一帧，之后的才会吞。
            try #require(port.scroll(event))
            try #require(rig.clocks.all.last).beat()
        }
        let before = run.timings.count, swallowed = port.now.swallowed

        let start = SuspendingClock().now
        try #require(port.flood(Self.notches, event))
        // 直方图最细一格是 100 微秒，再快分不出，另给一个平均值。
        let average = (SuspendingClock().now - start) / Self.notches

        #expect(run.timings.count - before == Self.notches)
        #expect(port.now.swallowed - swallowed == (animate ? Self.notches : 0))
        let p99 = run.timings.quantile(0.99)
        print("回调耗时（\(animate ? "判定、改写并吞下" : "判定加改写")，\(run.timings.count) 次）：P50 ≤ \(run.timings.quantile(0.5) / 1000) 微秒，P99 ≤ \(p99 / 1000) 微秒，最长 \(run.timings.longest / 1000) 微秒，平均 \(average.formatted(.units(allowed: [.microseconds], fractionalPart: .show(length: 1))))")
        #expect(p99 <= Self.limit)
        run.cancel()
        #expect(await run.finish())
    }
}
