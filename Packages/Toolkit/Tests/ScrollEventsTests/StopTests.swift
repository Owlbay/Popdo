import Contracts
import Foundation
@testable import ScrollEvents
import Testing
import ToolkitTestSupport

@MainActor @Suite struct 断开与收尾 {
    let rig = Rig()
    private func isEmpty(_ ledger: Ledger) -> Bool { ledger.entries().isEmpty }

    @Test func 开着时账上看得懂_关掉后账本为空() async throws {
        let center = ScrollCenter(kit: ScrollKit(taps: rig.taps, trust: rig.trust, time: rig.time, apps: rig.apps, pace: (.seconds(60), .seconds(1))), events: FakeSystemEvents())
        var states: [ScrollState] = []
        let session = try center.begin(.flip, for: rig.ledger.host) { states.append($0) }
        #expect(states.isEmpty)   // 总在返回之后才来
        #expect(await eventually { states.last == .running })
        #expect(await eventually { rig.ledger.entries().count == 3 })
        #expect(Set(rig.ledger.entries().map(\.label)) == ["滚动定时核对", "滚动处理线程", "滚轮事件拦截"])
        #expect(rig.taps.state.withLock { $0.quality } == .userInteractive)
        session.cancel()
        #expect(await session.finish())
        #expect(isEmpty(rig.ledger) && rig.taps.alive == 0 && rig.taps.enabled == 0)
        #expect(await eventually { states.last == .off })
    }

    /// 判定永久卡住。断开不等它，失效留给滚动线程醒来后自己做。
    @Test func 回调卡死时断开当场生效_失效只由滚动线程做() async throws {
        let latch = Latch(), (run, port) = try await rig.running(ScrollPolicy { _ in latch.wait(); return ScrollDecision() })
        port.send(.scrollWheel, try notch())
        #expect(latch.arrived())
        #expect(milliseconds { run.cancel() } < 200)
        #expect(!port.now.isEnabled && port.now.isValid && port.calls(.disable) == [here])
        #expect(await !run.finish())
        #expect(!isEmpty(rig.ledger) && port.now.isValid)   // 没退出就不放
        latch.open()
        #expect(await run.finish())
        #expect(port.calls(.invalidate) == [port.builder] && port.builder != here && port.calls(.disable).count == 1)
        #expect(isEmpty(rig.ledger))
    }

    /// 建的那一步不持锁，所以 `cancel()` 不等它；建成以后由建它的线程收掉。
    @Test func 还没建好就断开() async throws {
        let latch = Latch()
        rig.taps.state.withLock { $0.beforeBuild = { latch.wait() } }
        let run = rig.open()
        #expect(latch.arrived())
        #expect(milliseconds { run.cancel() } < 200)
        #expect(rig.taps.ports.isEmpty && run.boxed == nil)
        #expect(await !run.finish())
        latch.open()
        #expect(await run.finish())
        let port = try #require(rig.taps.ports.first)
        #expect(port.now.calls.map(\.call) == [.disable, .invalidate] && port.now.calls.allSatisfy { $0.thread == port.builder })
        #expect(!port.now.wasAttached && run.boxed == nil && rig.taps.alive == 0 && rig.taps.enabled == 0)
        #expect(isEmpty(rig.ledger) && run.state == .off)
    }

    /// 看护刚断开旧的一代，新线程停在建拦截器那一步。
    @Test func 正在重新开始时断开_不再有新的端口进盒子() async throws {
        let (run, old) = try await rig.running(), latch = Latch()
        rig.taps.state.withLock { $0.beforeBuild = { latch.wait() } }
        old.breakDown()
        run.review()
        #expect(latch.arrived())
        #expect(old.calls(.invalidate) == [old.builder] && run.boxed == nil)
        #expect(milliseconds { run.cancel() } < 200)
        latch.open()
        #expect(await run.finish())
        #expect(rig.taps.ports.count == 2 && rig.taps.ports.last?.now.wasAttached == false)
        run.review()
        #expect(run.boxed == nil && rig.taps.builds == 2 && rig.taps.alive == 0 && rig.taps.enabled == 0)
    }
    /// 旧的一代已经断开、新的还没起时 `cancel()`：会话级标志也要置上。
    @Test func 旧的一代已断开时_断开仍然拦住新的一代() async throws {
        let latch = Latch(), (run, old) = try await rig.running(ScrollPolicy { _ in latch.wait(); return ScrollDecision() })
        old.send(.scrollWheel, try notch())
        #expect(latch.arrived())
        old.breakDown()
        // 看护断开旧的一代以后，在等旧线程退出。
        let review = Task.detached { run.review() }
        #expect(await eventually { run.turn?.isCut.load(ordering: .acquiring) == true })
        run.cancel()
        latch.open()
        await review.value
        #expect(await run.finish())
        #expect(rig.taps.builds == 1 && run.state == .off && rig.taps.alive == 0)
    }

    @Test func 重复断开与收尾无害() async throws {
        let (run, port) = try await rig.running()
        for _ in 0..<3 { run.cancel() }
        async let a = run.finish(), b = run.finish()
        let both = await [a, b]
        #expect(both == [true, true])
        run.cancel()
        #expect(await run.finish())
        #expect(port.calls(.disable).count == 1 && port.calls(.invalidate).count == 1 && isEmpty(rig.ledger))
        run.update(.flip); run.clear()   // 关了以后再叫也没事
    }
    @Test func Owner作废等于断开() async throws {
        let center = ScrollCenter(kit: rig.kit, events: FakeSystemEvents()), (owner, end) = rig.ledger.hostLease()
        let session = try center.begin(.flip, for: owner) { _ in }
        #expect(await eventually { rig.taps.ports.first?.now.wasAttached == true })
        end()
        #expect(rig.taps.enabled == 0)   // 作废返回时已经停用
        #expect(await session.finish())
        #expect(rig.taps.alive == 0 && isEmpty(rig.ledger))
        #expect(throws: ActionError.disabled(.host)) { try center.begin(.flip, for: owner) { _ in } }
    }
    @Test func 同时只服务一个会话() async throws {
        let events = FakeSystemEvents(), center = ScrollCenter(kit: rig.kit, events: events), latch = Latch()
        let first = try center.begin(ScrollPolicy { _ in latch.wait(); return ScrollDecision() }, for: rig.ledger.host) { _ in }
        #expect(throws: ActionError.busy(.host, nil)) { try center.begin(.flip, for: rig.ledger.host) { _ in } }
        #expect(await eventually { rig.taps.ports.first?.now.wasAttached == true })
        try #require(rig.taps.ports.first).send(.scrollWheel, try notch())
        #expect(latch.arrived())
        // 关了但线程还卡着，也算在用：同一时刻只有一代线程活着。
        first.cancel()
        #expect(throws: ActionError.busy(.host, nil)) { try center.begin(.flip, for: rig.ledger.host) { _ in } }
        latch.open()
        #expect(await first.finish())
        let second = try center.begin(.flip, for: rig.ledger.host) { _ in }
        #expect(await eventually { rig.taps.builds == 2 && events.observerCount == 1 })
        second.cancel()
        #expect(await second.finish())
        #expect(await eventually { events.observerCount == 0 })
        #expect(center.rivals().isEmpty)
    }

    // MARK: 对撞，各 1000 轮

    /// 看护在查、滚动线程在重新启用、另一条线程在断开。
    @Test func 看护与重新启用与断开对撞() async throws {
        rig.taps.state.withLock { $0.onCall = { _ in usleep(.random(in: 0...20)) } }
        for round in 0..<1000 {
            let (run, port) = try await rig.running()
            await collide([{ run.review() }, { port.send(.tapDisabledByTimeout) }, { run.cancel(); port.seal() }])
            #expect(await run.finish(), "第 \(round) 轮")
            let log = port.now
            try #require(log.late.isEmpty && log.most == 1, "第 \(round) 轮：断开之后还有 \(log.late)，最多同时 \(log.most) 个线程")
            try #require(!log.isEnabled && !log.isValid && port.calls(.invalidate) == [port.builder], "第 \(round) 轮")
        }
        #expect(isEmpty(rig.ledger))
    }
    @Test func 看护重新开始与断开对撞() async throws {
        var caught = 0
        for round in 0..<1000 {
            let taps = FakeTaps(), rig = Rig(), kit = ScrollKit(taps: taps, trust: rig.trust, time: rig.time, apps: rig.apps, pace: nil)
            let run = ScrollRun(.flip, owner: rig.ledger.host, kit: kit, onChange: { _ in }) { _ in }
            run.open()
            try #require(await eventually { run.state == .running })
            taps.ports[0].breakDown()
            taps.state.withLock { $0.beforeBuild = { usleep(.random(in: 0...60)) } }
            let delay = UInt32.random(in: 0...250)
            let left = Mutexed<(boxed: FakePort?, outside: [FakePort])>((nil, []))
            await collide([{ run.review() }, {
                usleep(delay)
                run.cancel()
                let boxed = run.boxed as? FakePort
                #expect(boxed?.now.isEnabled != true)
                left.set((boxed, taps.ports.filter { $0 !== boxed && !$0.now.wasAttached }))
            }])
            #expect(await run.finish(), "第 \(round) 轮")
            // 断开返回时不在盒子里的，之后也没进去：进了盒子就一定会加入运行循环。
            let outside = left.value.outside
            try #require(outside.allSatisfy { !$0.now.wasAttached }, "第 \(round) 轮")
            for port in taps.ports where !port.now.wasAttached {
                caught += 1
                try #require(port.now.calls.map(\.call) == [.disable, .invalidate] && port.now.calls.allSatisfy { $0.thread == port.builder }, "第 \(round) 轮")
            }
            try #require(run.boxed == nil && taps.alive == 0 && taps.enabled == 0 && taps.builds <= 2, "第 \(round) 轮")
            #expect(rig.ledger.entries().isEmpty)
        }
        print("看护重新开始与断开对撞：\(caught) 轮撞在建拦截器那一步")
    }
    /// 几件事尽量同时开始，全做完才返回。
    private nonisolated func collide(_ jobs: [@Sendable () -> Void]) async {
        await withCheckedContinuation { done in
            DispatchQueue.global().async {
                DispatchQueue.concurrentPerform(iterations: jobs.count) { jobs[$0]() }
                done.resume()
            }
        }
    }
}
