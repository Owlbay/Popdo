import Contracts
import Testing
import ToolkitTestSupport
import TranslateCommon
import TranslateTestSupport

@MainActor @Suite struct EngineDirectoryTests {
    private let request = TranslationRequest(segments: ["a"], from: nil, to: "zh-Hans", route: .system)

    @Test("路线按组件次序给出，关着的引擎不创建实例") func routes() async throws {
        let desk = TranslateBench()
        #expect(desk.directory.engines.map(\.isOn) == [true, true])
        #expect(desk.directory.routes.map(\.title) == ["系统翻译", "DeepL", "有道"])
        try await desk.bench.runtime.disable(["translate.remote"])
        #expect(desk.directory.routes.map(\.title) == ["系统翻译"])
        #expect(desk.bench.instance(FakeRemoteEngine.self) == nil)
        #expect(desk.directory.engines == [EngineInfo(id: "translate.system", title: "系统翻译", isOn: true), EngineInfo(id: "translate.remote", title: "翻译接口", isOn: false)])
        #expect(throws: ActionError.disabled("translate.remote")) { try desk.directory.engine(for: TranslateBench.deepL.id) }
    }
    @Test("一个引擎都没装时没有路线") func none() {
        let desk = TranslateBench(engines: [])
        #expect(desk.directory.engines.isEmpty && desk.directory.routes.isEmpty)
        #expect(throws: ActionError.self) { try desk.directory.engine(for: .system) }
    }
    @Test("引擎开关与路线变化都会通知，凭据结束后不再听；关了再开仍收得到") func observing() async throws {
        let desk = TranslateBench()
        var count = 0
        let token = desk.directory.observe { count += 1 }
        desk.remote.routes = [TranslateBench.deepL]
        #expect(count == 1)
        try await desk.bench.runtime.disable(["translate.remote"])
        #expect(count > 1)
        let closed = count
        desk.remote.routes = []
        #expect(count == closed)   // 关着的引擎不听
        try desk.bench.runtime.enable(["translate.remote"])
        let reopened = count
        desk.remote.routes = [TranslateBench.deepL]
        #expect(count == reopened + 1)
        token.cancel()
        desk.remote.routes = []
        #expect(count == reopened + 1)
    }

    private func start(_ desk: TranslateBench) throws -> (any TranslationRun, FakeRun) {
        desk.local.onStart = { _ in }
        let run = try desk.directory.engine(for: .system).start(request, on: FakeStage())
        return (run, try #require(desk.local.last))
    }
    private func collect(_ run: any TranslationRun) async -> [TranslationEvent] {
        var events: [TranslationEvent] = []
        for await event in run.events { events.append(event) }
        return events
    }

    @Test("恰好一个终态，之后的都丢掉") func oneEnd() async throws {
        let (run, fake) = try start(TranslateBench())
        fake.send(.detected("en"), .partial("甲"), .failed(.offline), .partial("乙"))
        fake.finish()
        #expect(await collect(run) == [.detected("en"), .partial("甲"), .failed(.offline)])
    }
    @Test("引擎没给终态就停了，补一个「中途断开」") func dropped() async throws {
        let (run, fake) = try start(TranslateBench())
        fake.send(.partial("甲"))
        fake.drop()
        #expect(await collect(run) == [.partial("甲"), .failed(.interrupted)])
    }
    @Test("关掉引擎当场以「引擎已关」结束，之后吐的片段出不来") func closed() async throws {
        let desk = TranslateBench(), (run, fake) = try start(desk)
        try await desk.bench.runtime.disable(["translate.system"])
        fake.send(.partial("迟到"))
        fake.finish()
        #expect(await collect(run) == [.failed(.engineClosed)])
        #expect(fake.cancels == 1)
    }
    @Test("引擎卡住不理会取消，也当场以「已取消」结束") func cancelled() async throws {
        let (run, fake) = try start(TranslateBench())
        run.cancel()
        run.proceed()
        #expect(await collect(run) == [.failed(.cancelled)])
        #expect(fake.cancels == 1 && fake.proceeds == 0)
    }
}
