import CoreGraphics
import Foundation
@testable import ScrollEvents
import Testing
import ToolkitTestSupport

/// 回调里看到的目标应用（规格第 2 节「应用怎么认」）。
@MainActor @Suite struct 目标应用 {
    let rig = Rig(), seen = Mutexed<ScrollTarget?>(nil)
    private var policy: ScrollPolicy { ScrollPolicy { [seen] in seen.set($0.target); return ScrollDecision(flip: .vertical) } }
    private let notes = RunningApp(pid: 42, bundleID: "test.notes", path: "/Applications/Notes.app/Contents/MacOS/Notes")

    /// 滚一格，看判定拿到了什么。
    private func target(_ port: FakePort, _ pid: Int32 = 42) throws -> ScrollTarget? {
        #expect(port.scroll(try #require(ScrollWheel.make(lines: (3, 0), target: pid))))
        return seen.value
    }
    /// 补查的都办完了。
    private func settle(_ run: ScrollRun) { run.directory.queue.sync {} }

    @Test func 会话开始时填一次_之后跟着名单变_关掉就不再看() async throws {
        #expect(rig.apps.followers == 0)
        rig.apps.set([notes])
        let (run, port) = try await rig.running(policy)
        #expect(rig.apps.followers == 1)
        #expect(try target(port) == ScrollTarget(pid: 42, bundleID: "test.notes", path: notes.path, isKnown: true))
        // 没有 bundle ID 的给出路径。
        rig.apps.set([notes, RunningApp(pid: 43, bundleID: nil, path: "/usr/local/bin/tool")])
        #expect(try target(port, 43) == ScrollTarget(pid: 43, path: "/usr/local/bin/tool", isKnown: true))
        // 退出即删；编号给了别的应用，认的是新的。
        rig.apps.set([RunningApp(pid: 42, bundleID: "test.other", path: nil)])
        #expect(try target(port)?.bundleID == "test.other")
        #expect(rig.apps.lookups.isEmpty)
        run.cancel()
        #expect(await run.finish())
        #expect(await eventually { rig.apps.followers == 0 })
    }
    @Test func 没授权时不看有哪些应用() async {
        rig.trust.isGranted = false
        let run = rig.open(policy)
        #expect(await eventually { run.state == .needsPermission } && rig.apps.followers == 0)
        run.cancel()
    }
    @Test func 名单里没有的只补查一次_头一格当作不认识_反转照做() async throws {
        let agent = RunningApp(pid: 42, bundleID: "test.agent", path: "/agent")
        rig.apps.state.withLock { $0.others[42] = (7, agent) }
        let (run, port) = try await rig.running(policy), event = try notch()
        #expect(port.scroll(event) && ScrollDeltas(event).lines == (-3, -1))
        #expect(seen.value == ScrollTarget(pid: 42))
        settle(run)
        for _ in 0..<5 { #expect(try target(port) == ScrollTarget(pid: 42, bundleID: "test.agent", path: "/agent", isKnown: true)) }
        #expect(rig.apps.lookups == [42] && rig.apps.waits == [42])
        // 它退出就删，编号换了人要重新查。
        rig.apps.quit(42)
        rig.apps.state.withLock { $0.others[42] = (9, RunningApp(pid: 42, bundleID: "test.next", path: nil)) }
        #expect(try target(port) == ScrollTarget(pid: 42))
        settle(run)
        #expect(try target(port)?.bundleID == "test.next" && rig.apps.lookups == [42, 42])
        run.cancel()
        #expect(await run.finish())
        #expect(await eventually { rig.apps.waits.isEmpty })
    }
    @Test func 查不到也记下_不每格都查() async throws {
        rig.apps.state.withLock { $0.others[42] = (7, nil) }
        let (run, port) = try await rig.running(policy)
        for _ in 0..<5 { #expect(try target(port) == ScrollTarget(pid: 42)); settle(run) }
        #expect(rig.apps.lookups == [42])
        // 连进程都没有的也一样，等名单变了再看一次。
        var started = 0
        for _ in 0..<5 { #expect(try target(port, 44) == ScrollTarget(pid: 44)); settle(run); started += 1 }
        #expect(started == 5 && rig.apps.lookups == [42])
        rig.apps.state.withLock { $0.others[44] = (8, RunningApp(pid: 44, bundleID: "test.late", path: nil)) }
        rig.apps.set([notes])
        #expect(try target(port, 44) == ScrollTarget(pid: 44))
        settle(run)
        #expect(try target(port, 44)?.bundleID == "test.late")
        // 事件里没有目标时不查。
        #expect(try target(port, 0) == ScrollTarget(pid: 0))
        settle(run)
        #expect(rig.apps.lookups == [42, 44])
        run.cancel()
        #expect(await run.finish())
    }
    /// 补查的一会儿里进程退出、编号给了别人：查到的不算数。
    @Test func 查的前后启动时间不同就不记() async throws {
        let apps = rig.apps
        apps.state.withLock {
            $0.others[42] = (7, RunningApp(pid: 42, bundleID: "test.old", path: nil))
            $0.midway = { pid in apps.state.withLock { $0.others[pid] = (9, RunningApp(pid: pid, bundleID: "test.new", path: nil)); $0.midway = { _ in } } }
        }
        let (run, port) = try await rig.running(policy)
        #expect(try target(port) == ScrollTarget(pid: 42))
        settle(run)
        #expect(try target(port) == ScrollTarget(pid: 42))   // 没记旧的，又去查一次
        settle(run)
        #expect(try target(port)?.bundleID == "test.new" && apps.lookups == [42, 42])
        run.cancel()
        #expect(await run.finish())
    }
    /// 补查卡住时滚轮照常，关得掉，之后才回来的结果没人用。
    @Test func 补查很慢时不拖住滚轮() async throws {
        let latch = Latch(), apps = rig.apps
        apps.state.withLock { $0.others[42] = (7, notes); $0.midway = { _ in latch.wait() } }
        let (run, port) = try await rig.running(policy)
        #expect(try target(port) == ScrollTarget(pid: 42) && latch.arrived())
        for _ in 0..<5 { #expect(try target(port) == ScrollTarget(pid: 42)) }
        run.cancel()
        #expect(await run.finish())
        #expect(await eventually { apps.followers == 0 })
        latch.open(); settle(run)
        #expect(apps.lookups == [42] && apps.waits.isEmpty)
    }

    /// 只读，不改系统里的任何东西。
    @Test func 系统那一份认得出自己_也认得出不是应用的进程() async throws {
        let apps = SystemApps(), me = getpid()
        let start = try #require(apps.started(me))
        #expect(apps.started(me) == start && apps.started(1) != nil && apps.started(99_999_999) == nil)
        #expect(apps.find(1)?.path == "/sbin/launchd" && apps.find(1)?.bundleID == nil && apps.find(99_999_999) == nil)
        var lists: [[RunningApp]] = []
        let watch = apps.follow { lists.append($0) }
        #expect(lists.count == 1 && lists[0].contains { $0.bundleID == "com.apple.dock" && $0.path != nil })
        watch.cancel()
        // 等一个自己起的进程退出。
        let sleeper = Process(), isGone = Mutexed(false)
        sleeper.executableURL = URL(filePath: "/bin/sleep"); sleeper.arguments = ["60"]
        try sleeper.run()
        let cancel = apps.onExit(of: sleeper.processIdentifier) { isGone.set(true) }
        #expect(!isGone.value)
        sleeper.terminate()
        #expect(await eventually { isGone.value })
        cancel()
    }
}
