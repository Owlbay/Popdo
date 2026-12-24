import Contracts
import MicrophoneAccess
import Testing
import ToolkitTestSupport

/// 模拟的使用者：占住、报告开始，等到停止、锁屏或出错再放开。听写与录屏都是它，只差动作与叫法。
@MainActor private class Client: Component {
    nonisolated class var manifest: ComponentManifest { fatalError("由子类给出") }
    class var title: String { "" }
    let microphone: any MicrophoneService, events: any SystemEvents
    private var end: AsyncStream<ActionError?>.Continuation?
    private(set) var controls: [SessionControl] = []
    /// 模拟忘了收尾：停用时不放手。
    var isStuck = false
    private var kept: Hold?
    required init(context: ComponentContext) throws(ActionError) {
        microphone = try context.service(.microphone); events = try context.service(.systemEvents)
    }
    func perform(_ call: Invocation) async throws(ActionError) -> Content {
        let hold = call.action == "record.silent" ? nil : try occupy(for: call.id)
        defer { if isStuck { kept = hold } else { hold?.release() } }
        let (ends, end) = AsyncStream<ActionError?>.makeStream()
        self.end = end
        let watch = events.observe { if $0 == .locked || $0 == .willSleep { end.yield(.stale) } }
        defer { watch.cancel() }
        call.report(SessionStatus("进行中"))
        for await reason in ends { if let reason { throw reason }; return .empty }
        throw .cancelled
    }
    func occupy(for session: InvocationID) throws(ActionError) -> Hold { try microphone.acquire(as: Self.title, for: session) }
    func fail() { end?.yield(.failed(.internalError, "出错")) }
    func control(_ control: SessionControl, session: InvocationID) { controls.append(control); if control == .finish { end?.yield(nil) } }
    func shutdown() async throws(ActionError) { if !isStuck { kept?.release(); kept = nil } }
}
@MainActor private final class Dictation: Client {
    nonisolated override class var manifest: ComponentManifest {
        ComponentManifest(id: "test.dictation", title: "甲", enabledByDefault: true, actions: [
            ActionDescriptor(id: "dictate", title: "听写", requires: [Capability.microphone.id, Capability.systemEvents.id], onRepeat: .finish, controls: [.finish]),
        ])
    }
    override class var title: String { "听写" }
}
@MainActor private final class Recorder: Client {
    nonisolated override class var manifest: ComponentManifest {
        ComponentManifest(id: "test.recorder", title: "乙", enabledByDefault: true, actions: ["record.voice", "record.silent"].map {
            ActionDescriptor(id: $0, title: "录屏", requires: [Capability.microphone.id, Capability.systemEvents.id], controls: [.pause, .resume, .finish])
        })
    }
    override class var title: String { "录屏" }
}
/// 有自己的界面：占用提示自己显示，照 `acquire` 的说明改抛 `.cancelled`。
@MainActor private final class Prompter: Client {
    nonisolated override class var manifest: ComponentManifest {
        ComponentManifest(id: "test.prompter", title: "丙", enabledByDefault: true, actions: [
            ActionDescriptor(id: "prompt", title: "听写", requires: [Capability.microphone.id, Capability.systemEvents.id], controls: [.finish]),
        ])
    }
    override class var title: String { "听写" }
    private(set) var notes: [String] = []
    override func occupy(for session: InvocationID) throws(ActionError) -> Hold {
        do throws(ActionError) { return try super.occupy(for: session) } catch {
            guard case .busy = error, let user = microphone.user else { throw error }
            notes.append("\(user.title)正在用麦克风")
            throw .cancelled
        }
    }
}

@MainActor @Suite struct 麦克风占用 {
    let bench = Bench(Dictation.self, Recorder.self, Prompter.self), center: MicrophoneCenter
    init() { center = bench.addMicrophone() }
    /// 旁观者，只看谁在用。
    var user: MicrophoneUser? { center.service(for: bench.ledger.host).user }
    var isFree: Bool { user == nil && bench.ledger.entries().isEmpty }

    /// 开始并等到它报告「已开始」。
    func begin(_ action: ActionID) async throws -> (id: InvocationID, task: Task<Result<Content, ActionError>, Never>) {
        let call = Invocation(action: action, source: .menu), task = try bench.router.start(call)
        try #require(await eventually { bench.router.sessions.contains { $0.id == call.id && $0.status != nil } }, "没有开始")
        return (call.id, task)
    }

    /// 发起后被拒的原因。没被拒就会一直收音，当场取消，免得整套测试停在这里。
    func refusal(of action: ActionID) async throws -> ActionError? {
        let call = Invocation(action: action, source: .menu), task = try bench.router.start(call)
        #expect(await eventually { bench.router.sessions.first { $0.id == call.id }.map { $0.status != nil } ?? true })
        bench.router.cancel(call.id)
        return await task.value.failure
    }

    @Test func 登记_创建组件_查询与待命都不占用也不要授权() async throws {
        var listed = 0
        let bench = Bench(Dictation.self, Recorder.self)
        let service = bench.addMicrophone { listed += 1; return [MicrophoneDevice(id: "a", name: "内建麦克风")] }.service(for: bench.ledger.host)
        let dictation = try Dictation(context: bench.capabilities.context(for: bench.ledger.host, manifest: Dictation.manifest))
        #expect(bench.router.availability(of: "dictate", from: .menu) == nil && dictation.microphone.user == nil && listed == 0)
        #expect(service.devices.map(\.name) == ["内建麦克风"] && service.devices.map(\.id) == ["a"] && listed == 2)   // 每次现查
        #expect(bench.ledger.entries().isEmpty && bench.permissions.asked.isEmpty)
    }

    @Test func 录屏在用时听写被拒并得知占用者_暂停仍占着_停止后可交接() async throws {
        let recording = try await begin("record.voice")
        for control in [nil, SessionControl.pause, .resume] {
            if let control { bench.router.control(control, session: recording.id) }
            #expect(try await refusal(of: "dictate") == ActionError.busy("test.recorder", recording.id))
            #expect(user == MicrophoneUser(component: "test.recorder", session: recording.id, title: "录屏"))
        }
        #expect(bench.instance(Recorder.self)?.controls == [.pause, .resume] && bench.router.sessions.map(\.id) == [recording.id])   // 原任务没被打断
        bench.router.control(.finish, session: recording.id)
        _ = try await recording.task.value.get()
        #expect(isFree)
        let dictation = try await begin("dictate")
        #expect(user?.title == "听写" && user?.session == dictation.id)
        bench.router.cancel(dictation.id); _ = await dictation.task.value
        #expect(isFree)
    }

    @Test func 听写在用时有麦录屏被拒_改成不录麦克风就能录() async throws {
        let dictation = try await begin("dictate")
        #expect(try await refusal(of: "record.voice") == ActionError.busy("test.dictation", dictation.id))
        let silent = try await begin("record.silent")
        #expect(user?.session == dictation.id)
        bench.router.control(.finish, session: silent.id); _ = try await silent.task.value.get()
        #expect(user?.session == dictation.id)                            // 无麦录屏结束也不动别人的占用
        bench.router.control(.finish, session: dictation.id); _ = try await dictation.task.value.get()
        #expect(isFree)
    }

    @Test func 自己显示了占用提示_宿主不再提示一次() async throws {
        let recording = try await begin("record.voice")
        #expect(try await refusal(of: "prompt") == .cancelled)
        #expect(bench.instance(Prompter.self)?.notes == ["录屏正在用麦克风"] && bench.failures.isEmpty)
        #expect(try await refusal(of: "dictate") == ActionError.busy("test.recorder", recording.id))
        #expect(bench.failures == [.busy("test.recorder", recording.id)])   // 没有自己的界面，原样抛出由宿主提示
        bench.router.cancel(recording.id); _ = await recording.task.value
    }

    @Test func 无麦录屏期间听写照常() async throws {
        let silent = try await begin("record.silent")
        #expect(isFree)
        let dictation = try await begin("dictate")
        #expect(user?.title == "听写" && bench.router.sessions.count == 2)
        for id in [silent.id, dictation.id] { bench.router.cancel(id) }
        _ = await silent.task.value; _ = await dictation.task.value
        #expect(isFree)
    }

    /// 报了占用就停不下来，所以能力不登记 `status`。
    @Test func 正在听写时再按一次是停止_不是占用() async throws {
        let dictation = try await begin("dictate")
        #expect(bench.router.availability(of: "dictate", from: .menu) == nil)
        try await bench.run("dictate")
        _ = try await dictation.task.value.get()
        #expect(isFree && bench.failures.isEmpty)
    }

    enum Ending: CaseIterable { case error, lock, sleep, cancel, disable }
    @Test(arguments: Ending.allCases) func 出错_锁屏_休眠_取消_关闭功能都放开_暂停中也一样(ending: Ending) async throws {
        let recording = try await begin("record.voice")
        bench.router.control(.pause, session: recording.id)
        switch ending {
        case .error: bench.instance(Recorder.self)?.fail()
        case .lock: bench.events.send(.locked)
        case .sleep: bench.events.send(.willSleep)
        case .cancel: bench.router.cancel(recording.id)
        case .disable: try await bench.runtime.disable(["test.recorder"])
        }
        #expect(await recording.task.value.failure != nil && isFree)
        let dictation = try await begin("dictate")
        #expect(user?.session == dictation.id)
        bench.router.cancel(dictation.id); _ = await dictation.task.value
    }

    @Test func 没停干净时别人仍用不了_重试放开后恢复() async throws {
        let recording = try await begin("record.voice"), recorder = try #require(bench.instance(Recorder.self))
        recorder.isStuck = true
        await #expect(throws: ActionError.self) { try await bench.runtime.disable(["test.recorder"]) }
        #expect(bench.ledger.entries(of: "test.recorder").map(\.label) == ["麦克风"])
        #expect(try await refusal(of: "dictate") == ActionError.busy("test.recorder", recording.id))
        #expect(throws: ActionError.disabled("test.recorder")) { try recorder.microphone.acquire(as: "录屏", for: InvocationID()) }
        recorder.isStuck = false
        try await bench.runtime.release("test.recorder")
        #expect(isFree)
    }

    @Test func 重复释放与迟到释放不影响后来的使用者() async throws {
        let service = center.service(for: bench.ledger.host), first = InvocationID(), second = InvocationID()
        var old: Hold? = try service.acquire(as: "录屏", for: first)
        old?.release(); old?.release()
        let new = try center.service(for: Owner(component: "test.other", ledger: bench.ledger)).acquire(as: "听写", for: second)
        old?.release()
        await Task.detached { [old] in old?.release() }.value
        old = nil                                                         // deinit 会再放一次
        #expect(user?.session == second && !new.isReleased)
        #expect(throws: ActionError.busy("test.other", second)) { try service.acquire(as: "录屏", for: first) }
        await Task.detached { new.release() }.value
        #expect(isFree)
    }

    @Test func 自己的另一个会话也算占用_丢掉凭据即放开_共享的要都放开() throws {
        let service = center.service(for: bench.ledger.host), id = InvocationID()
        var hold: Hold? = try service.acquire(as: "听写", for: id)
        #expect(throws: ActionError.busy(.host, id)) { try service.acquire(as: "听写", for: InvocationID()) }
        let shared = try hold?.shared(with: bench.ledger.host)
        hold = nil
        #expect(user?.session == id)
        shared?.release()
        #expect(isFree)
    }

    @Test func 回到占用者的界面_它用完后不错认后来的() async throws {
        let recording = try await begin("record.voice"), service = center.service(for: bench.ledger.host)
        let old = try #require(service.user)
        service.reveal(old)
        #expect(bench.instance(Recorder.self)?.controls == [.reveal])
        bench.router.control(.finish, session: recording.id); _ = await recording.task.value
        let next = try await begin("record.voice")
        service.reveal(old)
        #expect(bench.instance(Recorder.self)?.controls == [.reveal, .finish] && service.user?.session == next.id)
        bench.router.cancel(next.id); _ = await next.task.value
        #expect(isFree)
    }

    @Test func 占用者用完后不再转达() throws {
        var shown: [InvocationID] = []
        let service = MicrophoneCenter(reveal: { shown.append($0) }).service(for: bench.ledger.host), first = InvocationID(), second = InvocationID()
        let old = try service.acquire(as: "录屏", for: first), user = try #require(service.user)
        service.reveal(user); old.release(); service.reveal(user)
        let new = try service.acquire(as: "录屏", for: second)
        service.reveal(user)
        #expect(shown == [first] && !new.isReleased)
    }
}
extension Result { fileprivate var failure: Failure? { if case .failure(let error) = self { error } else { nil } } }
