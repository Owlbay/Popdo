import Contracts
import Darwin
import SpeechCommon
@testable import SpeechInsert
import Testing
import ToolkitTestSupport

@MainActor @Suite("插入：写一次") struct InsertionTests {
    private let probe = FakeProbe(), ledger = Ledger()
    private func make() -> SystemTextInsertion { SystemTextInsertion(owner: ledger.host, probe: probe) { _ in } }

    @Test("领到能力但没用时什么都不查，也不听前台") func idle() {
        _ = make()
        #expect(probe.reads == 0 && probe.watchers == 0)
    }
    @Test("写进原来的输入框，核对得上") func inserts() async throws {
        let insertion = make(), ticket = await insertion.capture()
        #expect(ticket.appName == "文本编辑")
        #expect(await insertion.check(ticket) == nil)
        #expect(try await insertion.insert("四点\n交付", into: ticket) == .inserted)
        #expect(probe.written == ["四点 交付"] && probe.typed.isEmpty)
    }
    @Test("改不了选中文字的控件改发按键，只发给原来的应用") func types() async throws {
        probe.reading = .focus(.area(direct: false))
        let insertion = make(), ticket = await insertion.capture()
        #expect(try await insertion.insert("四点交付", into: ticket) == .inserted)
        #expect(probe.typed == [["四点交付"]] && probe.written.isEmpty && probe.target == 501)
    }
    @Test("核对不了：说可能已插入，不换路，也写不了第二次", arguments: [true, false]) func unverified(_ direct: Bool) async throws {
        probe.reading = .focus(.area(direct: direct))
        probe.takesText = false
        var waited = Duration.zero
        let insertion = SystemTextInsertion(owner: ledger.host, probe: probe) { waited += $0 }
        let ticket = await insertion.capture()
        #expect(try await insertion.insert("四点", into: ticket) == .unverified)
        #expect(probe.writes == 1 && waited > .zero && waited <= .seconds(1))
        await #expect(throws: ActionError.stale) { try await insertion.insert("四点", into: ticket) }
        #expect(await insertion.check(ticket) == .changed)
        #expect(probe.writes == 1)
    }
    @Test("对方过一会儿才处理完：等到了就算写进去", arguments: [true, false], [1, 3]) func late(_ direct: Bool, _ turn: Int) async throws {
        probe.reading = .focus(.area(direct: direct))
        probe.takesText = false
        var waits = 0
        let insertion = SystemTextInsertion(owner: ledger.host, probe: probe) { [probe] _ in
            waits += 1
            if waits == turn { probe.takesText = true; probe.take("四点") }
        }
        let ticket = await insertion.capture()
        #expect(try await insertion.insert("四点", into: ticket) == .inserted)
        #expect(probe.writes == 1 && waits == turn)
    }
    @Test("同时来两次也只写一次") func twice() async throws {
        let insertion = make(), ticket = await insertion.capture(), gate = Gate()
        probe.reader = gate
        let both = (0..<2).map { _ in Task { try? await insertion.insert("四点", into: ticket) } }
        #expect(await eventually { gate.arrivals == 2 })
        gate.open()
        var results: [InsertionOutcome?] = []
        for task in both { results.append(await task.value) }
        #expect(results.filter { $0 == .inserted }.count == 1 && probe.written == ["四点"])
    }
    @Test("复核没过就不写") func blocked() async throws {
        let insertion = make(), ticket = await insertion.capture()
        probe.reading = .focus(.area(3, 2))
        await #expect(throws: ActionError.stale) { try await insertion.insert("四点", into: ticket) }
        #expect(await insertion.check(ticket) == .hasSelection)
        probe.reading = .focus(.area())
        await #expect(throws: ActionError.stale) { try await insertion.insert("\n", into: ticket) }
        #expect(probe.writes == 0)
        #expect(await insertion.check(ticket) == nil)   // 取消选中后还是原来的位置
    }
    @Test("光标变过就不再恢复") func staysChanged() async {
        let insertion = make(), ticket = await insertion.capture()
        probe.reading = .focus(.area(5))
        #expect(await insertion.check(ticket) == .changed)
        probe.reading = .focus(.area())
        #expect(await insertion.check(ticket) == .changed)
    }
    @Test("录音期间切走又切回来也不插") func switchedAway() async {
        let insertion = make(), ticket = await insertion.capture()
        probe.bringFront(FrontApp(pid: 7))
        probe.bringFront(.editor)
        #expect(await insertion.check(ticket) == .changed)
    }
    @Test("自己的授权说明来过前台、又还回去，目标不变；一直停在自己这里则不插") func ownWindow() async {
        let insertion = make(), ticket = await insertion.capture(), own = FrontApp(pid: getpid(), isSelf: true)
        probe.bringFront(own)
        probe.bringFront(.editor)
        #expect(await insertion.check(ticket) == nil)
        probe.bringFront(own)
        #expect(await insertion.check(ticket) == .changed)
    }
    @Test("读对方的途中切走了：不写") func switchedWhileReading() async {
        let insertion = make(), ticket = await insertion.capture(), gate = Gate()
        probe.reader = gate
        let task = Task { try? await insertion.insert("四点", into: ticket) }
        #expect(await eventually { gate.arrivals == 1 })
        probe.bringFront(FrontApp(pid: 7))
        gate.open()
        #expect(await task.value == nil && probe.writes == 0)
    }
    /// 这两样前台监听都不管，只有读完再看一遍才拦得住。
    @Test("读对方的途中安全输入开了、或本应用自己来到前台：不写", arguments: [true, false]) func overtakenWhileReading(_ secure: Bool) async {
        let insertion = make(), ticket = await insertion.capture(), gate = Gate()
        probe.reader = gate
        let task = Task { await #expect(throws: ActionError.stale) { try await insertion.insert("四点", into: ticket) } }
        #expect(await eventually { gate.arrivals == 1 })
        if secure { probe.isSecureInputOn = true } else { probe.bringFront(FrontApp(pid: getpid(), isSelf: true)) }
        gate.open()
        await task.value
        #expect(probe.writes == 0)
        #expect(await insertion.check(ticket) == (secure ? .secure : .changed))
    }
    @Test("读对方的途中取消、放弃或停用了：不写", arguments: 0..<3) func endedWhileReading(_ way: Int) async {
        let (owner, end) = ledger.hostLease(), insertion = SystemTextInsertion(owner: owner, probe: probe) { _ in }
        let ticket = await insertion.capture(), gate = Gate()
        probe.reader = gate
        let task = Task { try? await insertion.insert("四点", into: ticket) }
        #expect(await eventually { gate.arrivals == 1 })
        switch way {
        case 0: task.cancel()
        case 1: insertion.discard(ticket)
        default: end()
        }
        gate.open()
        #expect(await task.value == nil && probe.writes == 0)
    }
    @Test("没有权限时照样给凭据，不读对方；之后补了权限也找不到当时的位置") func untrusted() async {
        probe.isTrusted = false
        let insertion = make(), ticket = await insertion.capture()
        #expect(ticket.appName == "文本编辑")
        #expect(await insertion.check(ticket) == .needsPermission)
        #expect(probe.reads == 0)
        probe.isTrusted = true
        #expect(await insertion.check(ticket) == .notFound)
    }
    @Test("密码框失去键盘后安全输入会关，仍按记下时的算") func secureAtCapture() async {
        probe.isSecureInputOn = true
        let insertion = make(), ticket = await insertion.capture()
        probe.isSecureInputOn = false
        #expect(await insertion.check(ticket) == .secure)
    }
    @Test("目标是本应用自己时不读也不插") func ownApp() async {
        probe.front = FrontApp(pid: getpid(), name: "Popdo", isSelf: true)
        let insertion = make(), ticket = await insertion.capture()
        #expect(await insertion.check(ticket) == .notFound)
        #expect(probe.reads == 0)
    }
    @Test("凭据都放掉、或功能关了，就不再听前台") func lets() async {
        let (owner, end) = ledger.hostLease(), insertion = SystemTextInsertion(owner: owner, probe: probe) { _ in }
        let first = await insertion.capture(), second = await insertion.capture()
        insertion.discard(first)
        #expect(probe.watchers == 1)
        #expect(await insertion.check(first) == .changed)
        #expect(await insertion.check(second) == nil)
        insertion.discard(second)
        #expect(probe.watchers == 0)
        let last = await insertion.capture()
        end()
        #expect(probe.watchers == 0)
        #expect(await insertion.check(last) == .changed)
        await #expect(throws: ActionError.disabled(.host)) { try await insertion.insert("四点", into: last) }
        #expect(probe.writes == 0)
    }
}
