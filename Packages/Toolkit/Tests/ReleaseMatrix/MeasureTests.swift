import Foundation
@testable import StageCheck
import Testing

private let baseline = Environment(chip: "Apple M1", memoryGiB: 8, system: "15.6")
private let mib = 1_048_576.0

@Suite struct 统计与判定 {
    /// 一轮 100 次唤起：`slow` 个是 `value` 毫秒，其余 50。次序打乱，结果不该受影响。
    private func wake(slow: Int = 0, _ value: Double? = 130) -> Round { Round((0..<100).map { $0 * 37 % 100 < slow ? value : 50 }) }
    private func verdict(_ rounds: [Round], _ metric: Metric, source: Source = .device, on environment: Environment = baseline, isJudged: Bool = true) -> Verdict {
        Cell(rounds: rounds).verdict(metric, source: source, environment: environment, isJudged: isJudged)
    }

    @Test func 唤起取升序第95项() {
        #expect(Round((1...100).reversed().map(Double.init)).statistic(.wake) == 95)
        #expect(wake(slow: 5).statistic(.wake) == 50 && wake(slow: 6).statistic(.wake) == 130)
    }
    @Test func 三轮都过才达标_不取平均() {
        #expect(verdict([wake(), wake(slow: 5), wake()], .wake) == .pass)
        #expect(verdict([wake(), wake(slow: 6), wake()], .wake) == .fail("第 2 轮超出 120.0 毫秒"))
    }
    /// 只有一次超时，第 95 项仍然好看，这一轮照样失败。
    @Test(arguments: [nil, 2000.5]) func 有一次超时该轮就失败_样本不删(_ value: Double?) {
        let bad = wake(slow: 1, value)
        #expect(bad.statistic(.wake) == 50 && bad.values.count == 100 && bad.timeouts(.wake) == 1)
        #expect(verdict([bad, wake(), wake()], .wake) == .fail("第 1 轮超时 1 次"))
        #expect(wake(slow: 1, 2000).timeouts(.wake) == 0)
    }
    @Test func 超时多到落在第95项上_结果写超时() {
        #expect(wake(slow: 6, nil).statistic(.wake) == nil && Cell(rounds: [wake(slow: 6, nil), wake()]).summary(.wake) == "超时 / 50.0 毫秒")
    }
    @Test func 内存取600个样本的中位数() {
        let values = (0..<600).map { $0 < 300 ? 79 * mib : 81 * mib }
        #expect(Round(values).statistic(.memory) == 80 * mib)
        let round = Round(values, seconds: 600, warmup: 120), heavy = Round((0..<600).map { $0 < 299 ? 79 * mib : 81 * mib }, seconds: 600, warmup: 120)
        #expect(verdict([round, round, round], .memory) == .pass)
        #expect(verdict([round, round, heavy], .memory) == .fail("第 3 轮超出 80.0 MiB"))
    }
    @Test func CPU按窗口累计_正好3秒算过() {
        func round(_ cpu: Double) -> Round { Round([cpu], seconds: 600, warmup: 120) }
        #expect(verdict([round(3), round(1), round(0)], .cpu) == .pass && verdict([round(1), round(3.1), round(1)], .cpu) == .fail("第 2 轮超出 3.00 单核秒"))
    }
    @Test func 样本或轮数不够_窗口不对时不给结论() {
        #expect(verdict([wake(), wake()], .wake) == .recorded("要 3 轮，只有 2 轮"))
        #expect(verdict([wake(), wake(), Round([50])], .wake) == .recorded("每轮要 100 个样本，这轮 1 个"))
        #expect(verdict(Array(repeating: Round([1], seconds: 60), count: 3), .cpu) == .recorded("空闲窗口要 600 秒，这轮 60 秒"))
    }
    @Test func 采样前没稳定够两分钟不给结论() {
        func three(_ warmup: Double?) -> [Round] { Array(repeating: Round([1], seconds: 600, warmup: warmup), count: 3) }
        #expect(verdict(three(120.02), .cpu) == .pass)
        #expect(verdict(three(0), .cpu) == .recorded("采样前要稳定 120 秒，这轮 0 秒") && verdict(three(nil), .cpu) == .recorded("采样前要稳定 120 秒，这轮 0 秒"))
    }
    /// 重任务连做五轮，不该被说成样本不够。
    @Test func 轮数只管推荐配置_多出来的另有说法() {
        let five = Array(repeating: wake(), count: 5)
        #expect(verdict(five, .wake, isJudged: false) == .recorded("预算只对推荐配置"))
        #expect(verdict(five, .wake) == .recorded("按 3 轮判定，这里有 5 轮"))
    }
    @Test func 设备不符_非推荐配置_没有预算时只记数值_替身永不算通过() {
        let good = Array(repeating: wake(), count: 3)
        for (chip, memory, system, isLow, text) in [("Apple M5 Max", 8, "15.1", false, "Apple M5 Max"), ("Apple M1", 16, "15.1", false, "16 GB 内存"), ("Apple M1", 8, "27.3", false, "macOS 27.3"), ("Apple M1", 8, "15.1", true, "低电量模式")] {
            #expect(verdict(good, .wake, on: Environment(chip: chip, memoryGiB: memory, system: system, isLowPower: isLow)) == .recorded("不是基准机（\(text)）"))
        }
        #expect(verdict(good, .wake, isJudged: false) == .recorded("预算只对推荐配置"))
        #expect(verdict(Array(repeating: Round([400]), count: 3), .firstOpen) == .recorded("没有预算"))
        #expect(verdict(good, .wake, source: .standIn) == .standIn)
        #expect(Cell(untested: "未交付（P2）").verdict(.wake, source: .device, environment: baseline, isJudged: true) == .untested("未交付（P2）"))
    }
}

/// 一份写好的进程表。
private struct FakeProbe: ProcessProbe {
    var parents: [Int32: [Int32]] = [:], inside: [Int32] = [], readings: [Int32: Reading] = [:]
    func children(of pid: Int32) -> [Int32] { parents[pid] ?? [] }
    func processes(inside bundle: String) -> [Int32] { inside }
    func read(_ pid: Int32) -> Reading? { readings[pid] }
}

@Suite struct 进程账 {
    private func reading(_ pid: Int32, start: UInt64 = 1, _ footprint: UInt64 = 10, cpu: Double = 0, wakeups: UInt64 = 0) -> Reading { Reading(ProcessKey(pid: pid, start: start), footprint: footprint, cpu: cpu, wakeups: wakeups) }

    @Test func 两条路找到的同一进程只算一次_孙进程也算_成环也停得下() {
        let probe = FakeProbe(parents: [1: [2, 3], 2: [4], 4: [1]], inside: [1, 3, 9], readings: Dictionary(uniqueKeysWithValues: [1, 2, 3, 4, 9].map { ($0, reading($0)) }))
        let tree = probe.tree(of: 1, bundle: "/a.app")
        #expect(tree.map(\.key.pid) == [1, 2, 3, 4, 9])
        var usage = Usage(from: tree)
        usage.take(tree + tree)
        #expect(usage.memory == [50])
    }
    @Test func 读不到的进程跳过() {
        #expect(FakeProbe(parents: [1: [2]], readings: [1: reading(1)]).tree(of: 1, bundle: nil).map(\.key.pid) == [1])
    }
    @Test func 只算窗口里的增量_中途退出的按最后一次_中途出现的从启动算起() {
        var usage = Usage(from: [reading(1, cpu: 100, wakeups: 1000), reading(2, cpu: 5, wakeups: 50)])
        usage.take([reading(1, 20, cpu: 100.5, wakeups: 1010), reading(2, 30, cpu: 6, wakeups: 55)])
        usage.take([reading(1, 20, cpu: 101, wakeups: 1020), reading(3, 7, cpu: 0.25, wakeups: 3)])        // 2 退出了，3 是短命的
        usage.take([reading(1, 20, cpu: 101.5, wakeups: 1030)])
        #expect(usage.memory == [50, 27, 20] && usage.cpu == 1.5 + 1 + 0.25 && usage.wakeups == 30 + 5 + 3)
    }
    @Test func 退出的又记在回收它的进程名下_不算两遍_两次采样之间来去的也不漏() {
        func parent(_ reaped: Double) -> Reading { Reading(ProcessKey(pid: 1, start: 1), footprint: 10, cpu: 0, wakeups: 0, reapedCPU: reaped) }
        var usage = Usage(from: [parent(4), reading(2, cpu: 1)])
        usage.take([parent(4), reading(2, cpu: 1.5)])
        usage.take([parent(5.75)])                                        // 2 又用了 0.25 才退出，被 1 回收时带着它一生的 1.75
        #expect(usage.cpu == 0.75)
        usage.take([parent(6)])                                           // 没被看见过的一个
        #expect(usage.cpu == 1)
    }
    @Test func 编号被重新使用时是另一个进程() {
        var usage = Usage(from: [reading(1), reading(2, start: 5, cpu: 9)])
        usage.take([reading(1), reading(2, start: 80, cpu: 0.5)])
        #expect(usage.cpu == 0.5)
    }

    /// 真实接口只对测试自己和它起的一个 sleep 读数。
    @Test func 真实读数_单位正确_找得到子进程() throws {
        let probe = SystemProcessProbe(), me = getpid(), child = Process()
        child.executableURL = URL(filePath: "/bin/sleep"); child.arguments = ["30"]
        try child.run()
        defer { child.terminate() }
        #expect(probe.tree(of: me, bundle: nil).map(\.key.pid).contains(child.processIdentifier))
        #expect(probe.processes(inside: "/bin").contains(child.processIdentifier) && SystemProcessProbe.path(of: child.processIdentifier) == "/bin/sleep")
        #expect(probe.read(1) == nil)                                     // 不归本用户
        func used() -> Double { var usage = rusage(); getrusage(RUSAGE_SELF, &usage); return Double(usage.ru_utime.tv_sec + usage.ru_stime.tv_sec) + Double(usage.ru_utime.tv_usec + usage.ru_stime.tv_usec) / 1e6 }
        let before = used(), start = try #require(probe.read(me)), deadline = Date.now.addingTimeInterval(0.3)
        while Date.now < deadline {}
        let after = used(), end = try #require(probe.read(me))
        #expect(end.cpu - start.cpu >= (after - before) * 0.9 - 0.01 && end.cpu >= before && start.footprint > 1_000_000 && start.key == end.key)
        #expect(start.key.start < mach_absolute_time())                   // 与路标同一把钟，首次打开才能相减
    }
}

@Suite struct 路标 {
    @Test func 读得出名称_类型_进程与时刻_别的行跳过() {
        let line = #"{"signpostName":"wake","signpostType":"end","processID":96750,"machTimestamp":17792038907715,"subsystem":"local.mactoolkit.app","eventMessage":""}"#
        #expect(Signpost(line: line) == Signpost(name: "wake", type: "end", pid: 96750, time: 17_792_038_907_715))
        #expect(Signpost(line: "Filtering the log data using \"subsystem\"") == nil && Signpost(line: "{\"a\":1}") == nil)
    }
    /// 名称两边各写一份，应用里改了这里要跟着改。
    @Test func 应用里留的正是这几个() throws {
        let app = root.appending(path: "App/Shell")
        let delegate = try String(contentsOf: app.appending(path: "AppDelegate.swift"), encoding: .utf8), panel = try String(contentsOf: app.appending(path: "Search/SearchPanel.swift"), encoding: .utf8)
        #expect(delegate.contains("OSSignposter(subsystem: \"\(Signpost.subsystem)\", category: \"\(Signpost.category)\")") && delegate.contains("emitEvent(\"\(Signpost.menuReady)\")"))
        #expect(panel.contains("beginInterval(\"\(Signpost.wake)\")") && panel.contains("endInterval(\"\(Signpost.wake)\""))
    }
}
