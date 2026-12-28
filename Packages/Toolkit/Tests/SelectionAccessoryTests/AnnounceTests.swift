import AppKit
@testable import CaptureShot
import Contracts
import Testing
import ToolkitTestSupport

/// 接「截图收场」的一方，兼作工具栏上三种别的去处：交出去就收场、结果留在选区里、只要位置。
final class Witness: ScriptedComponent {
    static var script = Script()
    nonisolated static let manifest = ComponentManifest(id: "test.witness", title: "收着", enabledByDefault: true, actions: [
        ActionDescriptor(id: "witness.shelf", title: "收着", accepts: [.image], entries: [.captured]),
        ActionDescriptor(id: "witness.keep", title: "钉住", symbol: "pin", accepts: [.image], entries: [.selectionToolbar], placement: .init(.primary, 10)),
        ActionDescriptor(id: "witness.read", title: "OCR", symbol: "text.viewfinder", accepts: [.image], followsSource: true, entries: [.selectionToolbar], placement: .init(.primary, 20), staysInSelection: true),
        ActionDescriptor(id: "witness.live", title: "录屏", symbol: "video", usesTarget: true, entries: [.selectionToolbar], placement: .init(.primary, 30)),
    ])
    let runner: ScriptRunner
    init(context: ComponentContext) throws(ActionError) { runner = ScriptRunner(context, Self.script) }
    func perform(_ call: Invocation) async throws(ActionError) -> Content { try await runner.perform(call) }
    func shutdown() async throws(ActionError) { try await runner.shutdown() }
}

/// 复制或保存成功后喊一声「有谁要这张图」（拖放架规格第 2 节「上架」表）。窗口不上屏。
extension 附属卡 { @MainActor @Suite struct 截图收场的通知 {
    private final class Log {
        var calls: [ActionID] = [], shelved: [(width: Int, target: ScreenTarget?)] = []
    }
    private let table: Table, log = Log()
    init() {
        Witness.script = Script()
        table = Table(with: Witness.self)
        Witness.script.perform = { [log] call, _ throws(ActionError) in
            log.calls.append(call.action)
            if call.source == .captured, case .image(let image) = call.input { log.shelved.append((image.width, call.target)) }
            call.input.release()
            return .empty
        }
    }
    /// 迟到的通知也该到了，图也都放掉了。
    private func settle() async throws {
        try await Task.sleep(for: .milliseconds(30))
        #expect(await eventually { table.isClean })
    }

    @Test(arguments: ["回车", "copy", "save"]) func 复制与保存_各通知一次_带着位置_照常收场(_ way: String) async throws {
        for turn in 1...2 {                                  // 每次都是新截图，每次都通知
            let task = try await table.open(), target = try #require(table.session?.target)
            if way == "回车" { table.enter() } else { table.click(way) }
            guard case .image(let image) = try await table.finish(task).get() else { throw ActionError.notAccepted }
            #expect(image.width == 940)
            image.release()
            #expect(await eventually { log.shelved.count == turn })
            #expect(log.shelved.last?.width == 940 && log.shelved.last?.target == target)
        }
        try await settle()
        #expect(log.shelved.count == 2 && table.bench.clipboard.writes.count == (way == "save" ? 0 : 2) && table.bench.files.saved.count == (way == "save" ? 2 : 0))
    }
    @Test(arguments: ["witness.keep", "witness.read", "witness.live"]) func 交给别的工具_不通知(_ id: String) async throws {
        let task = try await table.open()
        table.click(id)
        #expect(await eventually { log.calls.count == 1 })
        if id == "witness.read" {                            // 选区还留着
            #expect(await eventually { table.isReady })
            table.escape()
        }
        await table.finish(task)
        try await settle()
        #expect(log.calls.map(\.rawValue) == [id] && log.shelved.isEmpty)
    }
    @Test(arguments: ["取消", "锁屏", "剪贴板写不进", "没选位置", "存不进去"]) func 取消_中止与失败_不通知(_ way: String) async throws {
        let task = try await table.open()
        switch way {
        case "取消": table.escape()
        case "锁屏": table.bench.events.send(.locked)
        case "剪贴板写不进": table.bench.clipboard.error = .failed(.clipboard, "写不进去"); table.enter()
        default:
            table.bench.files.error = way == "没选位置" ? .cancelled : .failed(.file, "存不进去")
            table.click("save")
            #expect(await eventually { table.bench.files.names.count == 1 })
        }
        if way != "取消", way != "锁屏" {                      // 没办成，选区留着
            #expect(await eventually { table.isReady && table.session?.isAside == false })
            table.escape()
        }
        #expect(await table.finish(task) == .failure(way == "锁屏" ? .stale : .cancelled))
        try await settle()
        #expect(log.calls.isEmpty)
    }
    @Test func 对方没办成_复制照旧_不提示_账上归零() async throws {
        Witness.script.perform = { [log] call, _ throws(ActionError) in log.calls.append(call.action); throw .failed(.image, "放不下") }
        let task = try await table.open()
        table.enter()
        #expect(await table.finish(task).isSuccess)
        #expect(await eventually { log.calls == ["witness.shelf"] })
        try await settle()
        #expect(table.bench.clipboard.writes == [.image] && table.bench.failures.isEmpty)
    }
    @Test func 对方迟迟不返回_截图不等它() async throws {
        let gate = Gate()
        Witness.script.perform = { _, _ in await gate.wait(); return .empty }
        let task = try await table.open()
        table.enter()
        #expect(await table.finish(task).isSuccess)
        #expect(await eventually { gate.arrivals == 1 })
        gate.open()
        try await settle()
    }
} }
private extension Result { var isSuccess: Bool { if case .success = self { true } else { false } } }
