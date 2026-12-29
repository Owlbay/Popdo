import CommandRouting
import Contracts
import Foundation
import Testing
import ToolkitTestSupport

private final class Files: Component, SearchProviding {
    static var created = 0, lifted: [String] = [], tokened: [String] = [], error: ActionError?
    nonisolated static let manifest = ComponentManifest(id: "test.files", title: "文件", enabledByDefault: true,
        actions: [ActionDescriptor(id: "files.sync", title: "同步")],
        sources: [SearchSourceDescriptor(id: "files", title: "文件", order: 20), SearchSourceDescriptor(id: "folders", title: "目录", order: 30)])
    private(set) var asked: [String] = [], ended: [UUID] = [], update: (@MainActor (SearchBatch) -> Void)?
    var activities: [Activity] = []
    init(context: ComponentContext) throws(ActionError) { Self.created += 1; if let error = Self.error { throw error } }
    func perform(_ call: Invocation) async throws(ActionError) -> Content { .empty }
    func search(_ source: String, _ request: SearchRequest, update: @escaping @MainActor (SearchBatch) -> Void) -> Task<Void, Never>? {
        asked.append("\(source):\(request.text)"); self.update = update
        update(SearchBatch(items: [], isFinal: false))
        return Task {}
    }
    nonisolated static func lift(_ source: String, _ text: String) -> (tokens: [SearchToken], rest: String)? {
        MainActor.assumeIsolated { lifted.append("\(source):\(text)") }
        return ([], "剩下的")
    }
    nonisolated static func lift(_ source: String, _ text: String, at place: SearchToken?) -> (tokens: [SearchToken], rest: String)? {
        place.map { ([$0], "\(source):\(text)") } ?? lift(source, text)
    }
    nonisolated static func token(_ source: String, for file: URL) -> SearchToken? {
        MainActor.assumeIsolated { tokened.append("\(source):\(file.path)") }
        return source == "files" ? SearchToken(id: "1", source: source, title: file.lastPathComponent, symbol: "doc", value: "only:\(file.path)") : nil
    }
    func searchEnded(_ session: UUID) { ended.append(session) }
    func shutdown() async throws(ActionError) {}
}
/// 排在前面、也有活动，但不提供搜索。
private final class Clock: Component {
    static var created = 0
    nonisolated static let manifest = ComponentManifest(id: "test.clock", title: "钟", enabledByDefault: true, actions: [ActionDescriptor(id: "clock.go", title: "走")])
    var activities: [Activity] = [Activity(id: "tick", title: "走着", symbol: "clock", state: .listening)]
    init(context: ComponentContext) throws(ActionError) { Self.created += 1 }
    func perform(_ call: Invocation) async throws(ActionError) -> Content { .empty }
    func shutdown() async throws(ActionError) {}
}

@MainActor @Suite(.serialized) struct 活动与搜索的路由 {
    let bench: RouterBench, session = UUID()
    init() { Files.created = 0; Files.lifted = []; Files.tokened = []; Files.error = nil; Clock.created = 0; bench = RouterBench(Clock.self, Files.self) }
    var request: SearchRequest { SearchRequest(session: session, text: "合同") }

    @Test func 活动只问已存在的实例_按目录次序() async throws {
        #expect(bench.router.activities.isEmpty && Files.created == 0 && Clock.created == 0)
        _ = try await bench.run("files.sync")
        bench.instance(Files.self)?.activities = [Activity(id: "a", title: "甲", symbol: "doc", state: .running), Activity(id: "b", title: "乙", symbol: "doc", state: .paused)]
        #expect(bench.router.activities.map(\.activity.id) == ["a", "b"] && Clock.created == 0)
        _ = try await bench.run("clock.go")
        #expect(bench.router.activities.map { "\($0.component)/\($0.activity.id)" } == ["test.clock/tick", "test.files/a", "test.files/b"])
    }

    @Test func 首次查询才创建实例_停用后到达的批次丢弃() async throws {
        #expect(bench.router.searchSources.map(\.source.id) == ["files", "folders"] && bench.router.searchSources.allSatisfy { $0.component == "test.files" })
        bench.router.searchEnded(session)
        #expect(Files.created == 0)
        var batches = 0
        #expect(bench.router.search("folders", request) { _ in batches += 1 } != nil)
        let files = try #require(bench.instance(Files.self))
        #expect(files.asked == ["folders:合同"] && batches == 1 && Files.created == 1 && bench.router.sessions.isEmpty)   // 查询不算会话
        files.update?(SearchBatch(items: [], isFinal: true)); #expect(batches == 2)
        bench.router.searchEnded(session); #expect(files.ended == [session])
        bench.host.disable("test.files")
        files.update?(SearchBatch(items: [], isFinal: true)); #expect(batches == 2)
        bench.host.enable("test.files")
        files.update?(SearchBatch(items: [], isFinal: true)); #expect(batches == 2)                // 重开也不收旧的
    }

    @Test func 关着的与不存在的来源都查不到() {
        #expect(bench.router.search("没有", request) { _ in Issue.record("不该有结果") } == nil)
        bench.host.disable("test.files")
        #expect(bench.router.searchSources.isEmpty && bench.router.liftSearch("files", "ext:pdf") == nil)
        #expect(bench.router.search("files", request) { _ in Issue.record("不该有结果") } == nil)
        #expect(Files.created == 0 && Files.lifted.isEmpty)
    }

    @Test func 提取条件不创建实例() {
        #expect(bench.router.liftSearch("files", "ext:pdf 合同")?.rest == "剩下的" && bench.router.liftSearch("没有", "x") == nil)
        #expect(Files.lifted == ["files:ext:pdf 合同"] && Files.created == 0)
    }

    @Test func 提取条件带着现在的位置_同样不创建实例() {
        let place = SearchToken(id: "1", source: "files", title: "桌面", symbol: "folder", value: "at:/桌面", trail: [])
        let lifted = bench.router.liftSearch("files", "合同/", at: place)
        #expect(lifted?.tokens == [place] && lifted?.rest == "files:合同/" && Files.lifted.isEmpty)
        #expect(bench.router.liftSearch("files", "合同/", at: nil)?.rest == "剩下的" && bench.router.liftSearch("没有", "x", at: place) == nil)
        bench.host.disable("test.files")
        #expect(bench.router.liftSearch("files", "合同/", at: place) == nil && Files.created == 0)
    }

    @Test func 要一个文件的标签_不创建实例_来源关着连地址都不给() {
        let file = URL(filePath: "/dev/null/登录报错.png")
        let token = bench.router.searchToken("files", for: file)
        #expect(token?.title == "登录报错.png" && token?.source == "files" && token?.value == "only:/dev/null/登录报错.png")
        #expect(bench.router.searchToken("folders", for: file) == nil && bench.router.searchToken("没有", for: file) == nil)
        #expect(Files.tokened == ["files:/dev/null/登录报错.png", "folders:/dev/null/登录报错.png"])
        bench.host.disable("test.files")
        #expect(bench.router.searchToken("files", for: file) == nil && Files.tokened.count == 2 && Files.created == 0)
        bench.host.enable("test.files")
        #expect(bench.router.searchToken("files", for: file) != nil && Files.created == 0)
    }

    @Test func 实例建不起来时给一批带原因的终态() {
        Files.error = .needsSetup("先选目录")
        var last: SearchBatch?
        #expect(bench.router.search("files", request) { last = $0 } == nil)
        #expect(last?.isFinal == true && last?.failure == .needsSetup("先选目录"))
    }
}
