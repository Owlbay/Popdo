import Contracts
import Foundation
@testable import ScrollEvents
import Testing
import ToolkitTestSupport

@MainActor @Suite struct 看护 {
    let rig = Rig()

    /// 收尾，核对没留下东西。
    private func close(_ run: ScrollRun) async {
        run.cancel()
        #expect(await run.finish())
        #expect(rig.taps.alive == 0 && rig.taps.enabled == 0 && rig.ledger.entries().isEmpty)
    }

    // MARK: 授权

    @Test func 一切正常时核对多少次都不变() async throws {
        let (run, port) = try await rig.running()
        for _ in 0..<5 { rig.time.pass(2000); run.review() }
        #expect(run.state == .running && port.now.isEnabled && rig.taps.builds == 1)
        await close(run)
    }
    @Test func 授权没了就断开() async throws {
        let (run, port) = try await rig.running()
        rig.trust.isGranted = false
        #expect(port.now.isEnabled)
        run.review()
        #expect(run.state == .needsPermission && !port.now.isEnabled)
        #expect(await eventually { !port.now.isValid })   // 不等 cancel，线程自己收尾
        // 不自己再试：要用户或组件重新开始。
        rig.trust.isGranted = true
        run.review()
        #expect(run.state == .needsPermission && rig.taps.builds == 1)
        await close(run)
    }
    @Test func 没授权时不去建() async throws {
        rig.trust.isGranted = false
        let run = rig.open()
        #expect(run.state == .needsPermission && rig.taps.builds == 0 && rig.ledger.entries().isEmpty)
        await close(run)
    }
    @Test func 系统说有却建不成() async throws {
        rig.taps.state.withLock { $0.refuses = true }
        let run = rig.open()
        #expect(await eventually { run.state == .refused(.blocked) })
        run.review()
        #expect(run.state == .refused(.blocked) && rig.taps.builds == 1)
        await close(run)
    }
    /// 建的那一刻授权刚被收走：照实说没授权，不说「系统没有放行」。
    @Test func 建不成时再问一次授权() async throws {
        let trust = rig.trust
        rig.taps.state.withLock { $0.refuses = true; $0.beforeBuild = { trust.isGranted = false } }
        let run = rig.open()
        #expect(await eventually { run.state == .needsPermission })
        await close(run)
    }
    @Test func 只放行部分应用时不去建_运行中变成部分就断开() async throws {
        rig.trust.coversEveryApp = false
        let first = rig.open()
        #expect(first.state == .refused(.partial) && rig.taps.builds == 0)
        await close(first)

        rig.trust.coversEveryApp = true
        let (second, port) = try await rig.running()
        rig.trust.coversEveryApp = false
        second.review()
        #expect(second.state == .refused(.partial) && !port.now.isEnabled && rig.taps.builds == 1)
        await close(second)

        rig.trust.coversEveryApp = true
        let (third, _) = try await rig.running()
        #expect(third.state == .running && rig.taps.builds == 2)
        await close(third)
    }

    // MARK: 卡住

    @Test(arguments: ["回调", "定时器", "留话"]) func 滚动线程卡住就从外面断开(_ place: String) async throws {
        let latch = Latch(), (run, port) = try await rig.running(ScrollPolicy { _ in latch.wait(); return ScrollDecision() })
        let thread = try #require(run.turn).thread
        switch place {
        case "回调": port.send(.scrollWheel, try notch())
        case "定时器": thread.post { thread.after(0) { latch.wait() } }
        default: thread.post { latch.wait() }
        }
        #expect(latch.arrived())
        rig.time.pass(250)
        run.review()
        #expect(run.state == .running && port.now.isEnabled)   // 恰好 250 毫秒不算
        rig.time.pass(1)
        run.review()
        #expect(run.state == .failed && !port.now.isEnabled && port.now.isValid)
        run.review()
        #expect(rig.taps.builds == 1)   // 卡死的不重开
        latch.open()
        await close(run)
        #expect(port.calls(.invalidate) == [port.builder])
    }
    /// 做完一件再做一件，每件都不久，加起来再久也不算卡。
    @Test func 一件接一件不算卡住() async throws {
        let time = rig.time, (run, port) = try await rig.running(ScrollPolicy { _ in time.pass(200); return ScrollDecision() })
        for _ in 0..<5 { #expect(port.scroll(try notch())) }
        run.review()
        #expect(run.state == .running)
        await close(run)
    }
    /// 休眠时停走的时钟本来就不走；这里让它走一小时，单看「醒来第一次只重新起算」。
    @Test func 回调途中休眠一小时再醒_状态不变() async throws {
        let latch = Latch(), events = FakeSystemEvents(), center = ScrollCenter(kit: rig.kit, events: events)
        let run = try #require(try center.begin(ScrollPolicy { _ in latch.wait(); return ScrollDecision() }, for: rig.ledger.host) { _ in } as? ScrollRun)
        #expect(await eventually { run.state == .running && run.isIdle })
        let port = try #require(rig.taps.ports.first)
        port.send(.scrollWheel, try notch())
        #expect(latch.arrived())
        events.send(.willSleep)
        rig.time.pass(3_600_000)
        events.send(.didWake)
        run.review()
        #expect(run.state == .running && port.now.isEnabled)
        rig.time.pass(200)
        run.review()
        #expect(run.state == .running)      // 从醒来那次核对起才 200 毫秒
        latch.open()
        #expect(await eventually { run.isIdle })
        rig.time.pass(2000)
        run.review()
        #expect(run.state == .running && port.now.isEnabled && rig.taps.builds == 1)
        await close(run)
    }
    @Test func 醒来后仍卡着_再下一次就断开() async throws {
        let latch = Latch(), (run, port) = try await rig.running(ScrollPolicy { _ in latch.wait(); return ScrollDecision() })
        port.send(.scrollWheel, try notch())
        #expect(latch.arrived())
        run.wake()
        run.review()
        rig.time.pass(2000)
        run.review()
        #expect(run.state == .failed && !port.now.isEnabled)
        latch.open()
        await close(run)
    }

    // MARK: 重开

    @Test func 停用通知来了就重新启用_不换新的() async throws {
        let (run, port) = try await rig.running()
        port.breakDown()
        #expect(port.deliver(.tapDisabledByTimeout))
        #expect(port.now.isEnabled && port.calls(.enable) == [port.builder] && rig.taps.builds == 1 && run.state == .running)
        await close(run)
    }
    @Test func 悄悄停了就重新开始_用新的线程和端口() async throws {
        let (run, old) = try await rig.running()
        old.breakDown()
        run.review()
        #expect(await eventually { run.state == .running && rig.taps.ports.count == 2 })
        #expect(!old.now.isValid && old.calls(.invalidate) == [old.builder])
        let new = try #require(rig.taps.ports.last), event = try notch()
        #expect(new.scroll(event) && ScrollDeltas(event).lines == (-3, 1))   // 规则跟着到了新的一代
        await close(run)
    }
    /// 端口已经失效的，看护查到的也是「没开着」。
    @Test func 查询时已失效也重新开始() async throws {
        let (run, old) = try await rig.running()
        old.invalidate()
        run.review()
        #expect(await eventually { run.state == .running && rig.taps.ports.count == 2 })
        await close(run)
    }
    /// 重新启用与重新开始合在一起算，60 秒内 3 次；再断就停下。
    @Test(arguments: [0, 1, 3]) func 次数用完就停下(_ byNotice: Int) async throws {
        let (run, _) = try await rig.running()
        func breakOnce(_ index: Int) async throws {
            let port = try #require(rig.taps.ports.last)
            port.breakDown()
            if index < byNotice {
                #expect(port.deliver(.tapDisabledByUserInput))
            } else {
                run.review()
                try #require(await eventually { run.state != .starting && run.isIdle })
            }
        }
        for index in 0..<3 {
            try await breakOnce(index)
            #expect(run.state == .running && rig.taps.enabled == 1)
            rig.time.pass(1000)
        }
        let builds = rig.taps.builds
        #expect(builds == 4 - byNotice)
        try await breakOnce(byNotice == 3 ? 0 : 3)   // 第 4 次：两条路各试到
        #expect(run.state == .failed && rig.taps.enabled == 0)
        run.review()
        #expect(rig.taps.builds == builds && run.state == .failed)
        await close(run)
    }
    /// 用户点「重新开始」就是停掉旧的再开一个，又能重开 3 次。
    @Test func 重新开始后重开次数归零() async throws {
        for _ in 0..<2 {
            let (run, _) = try await rig.running(), builds = rig.taps.builds
            for index in 1...4 {
                try #require(rig.taps.ports.last).breakDown()
                run.review()
                try #require(await eventually { run.state != .starting && run.isIdle })
                #expect(run.state == (index == 4 ? .failed : .running))
            }
            #expect(rig.taps.builds == builds + 3)
            await close(run)
        }
    }
    @Test func 隔够60秒重新算() async throws {
        let (run, port) = try await rig.running()
        for _ in 0..<8 {
            port.breakDown()
            #expect(port.deliver(.tapDisabledByTimeout))
            #expect(run.state == .running && port.now.isEnabled)
            rig.time.pass(20_000)
        }
        await close(run)
    }
    /// 线程卡在一件不到 250 毫秒的事里，拦截器又停了：等不到它退出，就不起新的。
    @Test func 旧线程没退出就不重开() async throws {
        let latch = Latch(), (run, port) = try await rig.running(ScrollPolicy { _ in latch.wait(); return ScrollDecision() })
        port.send(.scrollWheel, try notch())
        #expect(latch.arrived())
        port.breakDown()
        run.review()
        #expect(run.state == .failed && rig.taps.builds == 1)
        latch.open()
        await close(run)
        #expect(rig.taps.builds == 1)
    }

    // MARK: 定时

    @Test func 看护自己会跑_停下后定时器也没了() async throws {
        let center = ScrollCenter(kit: ScrollKit(taps: rig.taps, trust: rig.trust, time: rig.time, apps: rig.apps, pace: (.milliseconds(5), .milliseconds(1))), events: FakeSystemEvents())
        var states: [ScrollState] = []
        let session = try center.begin(.flip, for: rig.ledger.host) { states.append($0) }
        #expect(await eventually { states.last == .running })
        rig.trust.isGranted = false
        #expect(await eventually { states.last == .needsPermission })
        #expect(await eventually { rig.ledger.entries().isEmpty })   // 停下以后线程、来源、定时器都没了，不用等关闭
        session.cancel()
        #expect(await session.finish())
        #expect(await eventually { states.last == .off })
        #expect(states.count { $0 == .off } == 1)
    }
    @Test func 正式的节奏与优先级() async throws {
        let pace = try #require(ScrollKit.system.pace)
        #expect(pace.every == .seconds(2) && pace.leeway == .seconds(1))
        let (run, _) = try await rig.running()
        #expect(run.queue.qos == .userInitiated)
        await close(run)
    }
}

/// 给组件测试用的替身，规矩与正式的一样。
@MainActor @Suite struct 滚动服务的替身 {
    @Test func 一个会话_作废即取消_收尾后账本为空() async throws {
        let scroll = FakeScrollEvents(), ledger = Ledger(), (owner, end) = ledger.hostLease()
        var states: [ScrollState] = []
        let session = try scroll.begin(.flip, for: owner) { states.append($0) }
        #expect(states.isEmpty)
        #expect(await eventually { states == [.starting, .running] })
        #expect(throws: ActionError.busy(.host, nil)) { try scroll.begin(.flip, for: ledger.host) { _ in } }
        let sample = ScrollSample(pixels: ScrollVector(vertical: 1), lines: .zero, seconds: 0, target: ScrollTarget(pid: 1))
        #expect(scroll.session?.decide(sample).flip == [.vertical, .horizontal])
        session.update(ScrollPolicy { _ in ScrollDecision() })
        #expect(scroll.session?.decide(sample) == ScrollDecision())
        scroll.finishes = false
        end()
        #expect(scroll.session?.isCancelled == true)
        #expect(await !session.finish())
        #expect(!ledger.entries().isEmpty)
        scroll.finishes = true
        #expect(await session.finish())
        #expect(ledger.entries().isEmpty && scroll.begins == 1)
        scroll.session?.report(.failed)
        #expect(states == [.starting, .running])
    }
}
