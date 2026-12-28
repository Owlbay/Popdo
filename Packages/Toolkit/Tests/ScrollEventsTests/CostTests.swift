import Foundation
@testable import ScrollEvents
import Testing
import ToolkitTestSupport

/// 回调单次耗时的微基准（规格第 11 节：P99 不超过 1 毫秒）。端口是替身，事件只在内存里；时刻用系统的，读的就是服务自己记的直方图。
/// 这里只守上限的一半，具体数字打印出来看，不写成随机器波动的断言。判定用的是和组件同样形状的替身：查排除名单、看修饰键。
///
/// 用真的时钟，线程被别的程序抢占也算在回调头上：满三次超过 20 毫秒，会话就按设计转 `slow`，后面的格不再吞，量到的不是「吞下」。
/// 所以分成几批，每批一个新会话；中途转了 `slow` 的那批整个作废，换一个会话重来。真的变慢时每批都会转，次数用完就失败。
@Suite struct 回调耗时 {
    static let batches = 10, notches = 10_000, limit: UInt64 = 500_000
    /// 两种情形各自最多作废几批。
    static let spares = 30

    private struct Batch { var swallowed: Int, state: ScrollState, p50: UInt64, p99: UInt64, longest: UInt64, spent: Duration }
    /// 开一个会话，喂一批，关掉。
    private func feed(_ animate: Bool) async throws -> Batch {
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
        let spent = SuspendingClock().now - start

        #expect(run.timings.count - before == Self.notches)
        let batch = Batch(swallowed: port.now.swallowed - swallowed, state: run.state, p50: run.timings.quantile(0.5), p99: run.timings.quantile(0.99),
                          longest: run.timings.longest, spent: spent)
        run.cancel()
        #expect(await run.finish())
        return batch
    }

    @Test(arguments: [false, true]) func 喂十万格_P99在上限一半以内(_ animate: Bool) async throws {
        let wanted = animate ? Self.notches : 0
        var good: [Batch] = [], spoiled: [Batch] = []
        while good.count < Self.batches {
            let batch = try await feed(animate)
            if batch.swallowed == wanted { good.append(batch); continue }
            // 只有转了 `slow` 才许重来，别的原因没吞全就是错。
            try #require(batch.state == .passthrough(.slow), "没有转 slow，却只吞了 \(batch.swallowed) 格，状态 \(batch.state)")
            spoiled.append(batch)
            try #require(spoiled.count <= Self.spares, "已有 \(spoiled.count) 批中途转了 slow，只量成 \(good.count) 批；作废的单次最长 \(spoiled.map { $0.longest / 1000 }) 微秒。不是机器太忙，就是回调真的慢了")
        }
        // 直方图最细一格是 100 微秒，再快分不出，另给一个平均值。
        let p99 = good.map(\.p99).max() ?? 0, average = good.reduce(Duration.zero) { $0 + $1.spent } / (Self.batches * Self.notches)
        #expect(good.reduce(0) { $0 + $1.swallowed } == (animate ? 100_000 : 0))
        print("回调耗时（\(animate ? "判定、改写并吞下" : "判定加改写")，\(good.count) 批各 \(Self.notches) 次，作废 \(spoiled.count) 批）：各批里最大的 P50 ≤ \((good.map(\.p50).max() ?? 0) / 1000) 微秒，P99 ≤ \(p99 / 1000) 微秒，最长 \((good.map(\.longest).max() ?? 0) / 1000) 微秒，平均 \(average.formatted(.units(allowed: [.microseconds], fractionalPart: .show(length: 1))))")
        #expect(p99 <= Self.limit)
    }
}
