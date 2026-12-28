import CommandRouting
import Contracts
import Testing
import ToolkitTestSupport

private final class Source: ScriptedComponent {
    static var script = Script()
    nonisolated static let manifest = ComponentManifest(id: "test.source", title: "来源", enabledByDefault: true, actions: [
        ActionDescriptor(id: "source.open", title: "打开"),
    ], optional: [Capability.handoff.id])
    let runner: ScriptRunner, handoff: any ActionHandoff, owner: Owner
    init(context: ComponentContext) throws(ActionError) {
        runner = ScriptRunner(context, Self.script); handoff = try context.service(.handoff); owner = context.owner
    }
    func perform(_ call: Invocation) async throws(ActionError) -> Content { try await runner.perform(call) }
    func shutdown() async throws(ActionError) { try await runner.shutdown() }
}
private final class Keeper: ScriptedComponent {
    static var script = Script()
    nonisolated static let manifest = ComponentManifest(id: "test.keeper", title: "接收", enabledByDefault: true, actions: [
        ActionDescriptor(id: "keeper.a", title: "甲", accepts: [.image], entries: [.captured]),
        ActionDescriptor(id: "keeper.b", title: "乙", accepts: [.image], entries: [.captured]),
        ActionDescriptor(id: "keeper.text", title: "只收文字", accepts: [.text], entries: [.captured]),
    ])
    let runner: ScriptRunner
    init(context: ComponentContext) throws(ActionError) { runner = ScriptRunner(context, Self.script) }
    func perform(_ call: Invocation) async throws(ActionError) -> Content { try await runner.perform(call) }
    func shutdown() async throws(ActionError) { try await runner.shutdown() }
}

@MainActor @Suite(.serialized) struct 截图收场 {
    let bench: RouterBench, gate = Gate()
    init() { Source.script = Script(); Keeper.script = Script(); bench = RouterBench(Source.self, Keeper.self) }

    /// 发起方照真实来源的写法：喊一声，马上释放自己的图。
    private func announce() async throws {
        try await bench.run("source.open")
        let source = try #require(bench.instance(Source.self))
        let image = try ImageRef(copying: TestImage.make(), scale: 1, owner: source.owner)
        source.handoff.announceCaptured(image, from: source.owner)
        image.release()
    }
    private var heldBySource: Bool { !bench.ledger.entries(of: "test.source").isEmpty }

    @Test func 接受图片的动作各拿到一份() async throws {
        var got: [ActionID] = [], sources: Set<EntryID> = [], widths: [Int] = []
        Keeper.script.perform = { call, owner throws(ActionError) in
            got.append(call.action); sources.insert(call.source)
            if case .image(let image) = call.input { widths.append(try image.cgImage().width) }
            return .image(try ImageRef(copying: TestImage.make(), scale: 1, owner: owner))   // 交回的结果也不能漏
        }
        try await announce()
        #expect(await eventually { got.count == 2 && bench.ledger.entries().isEmpty })
        #expect(got.sorted() == ["keeper.a", "keeper.b"] && sources == [.captured] && widths == [200, 200])
    }

    @Test func 没有接收方时什么都不发生() async throws {
        bench.host.disable("test.keeper")
        try await announce()
        #expect(bench.ledger.entries().isEmpty && Keeper.script.created == 0 && bench.failures.isEmpty)
    }

    @Test func 接收方挂起时立即返回_发起方停用不留占用也不打断对方() async throws {
        var finished = 0
        Keeper.script.perform = { [gate] call, _ throws(ActionError) in
            await gate.wait()
            if case .image(let image) = call.input { _ = try image.cgImage() }
            finished += 1
            return .empty
        }
        try await announce()                                   // 返回时闸还关着
        #expect(await eventually { gate.arrivals == 2 })
        #expect(finished == 0 && heldBySource)
        bench.host.disable("test.source")
        #expect(!heldBySource)                                 // 停用当场放掉，不等对方
        gate.open()
        #expect(await eventually { finished == 2 && bench.ledger.entries().isEmpty })
    }

    @Test func 一个接收方抛错_不影响别的_账本上不留图片() async throws {
        var kept = 0
        Keeper.script.perform = { call, _ throws(ActionError) in
            if call.action == "keeper.a" { throw .failed(.image, "放不下") }
            kept += 1
            return .empty
        }
        try await announce()
        #expect(await eventually { kept == 1 && bench.router.sessions.isEmpty && bench.ledger.entries().isEmpty })
        #expect(bench.failures.isEmpty && bench.unattended.isEmpty)
    }
}
