import Contracts
import Foundation
import PluginRuntime
import Synchronization
import Testing
import ToolkitTestSupport

final class One: ScriptedComponent {
    static var script = Script()
    nonisolated static let manifest = ComponentManifest(id: "t.one", title: "一", enabledByDefault: true, actions: [ActionDescriptor(id: "one", title: "一")])
    let runner: ScriptRunner
    init(context: ComponentContext) throws(ActionError) { runner = ScriptRunner(context, Self.script) }
    func perform(_ call: Invocation) async throws(ActionError) -> Content { try await runner.perform(call) }
    var unsaved: [UnsavedItem] { runner.unsaved }
    func shutdown() async throws(ActionError) { try await runner.shutdown() }
}
final class Two: ScriptedComponent {
    static var script = Script()
    nonisolated static let manifest = ComponentManifest(id: "t.two", title: "二", enabledByDefault: false, actions: [ActionDescriptor(id: "two", title: "二")])
    let runner: ScriptRunner
    init(context: ComponentContext) throws(ActionError) { runner = ScriptRunner(context, Self.script) }
    func perform(_ call: Invocation) async throws(ActionError) -> Content { try await runner.perform(call) }
    var unsaved: [UnsavedItem] { runner.unsaved }
    func shutdown() async throws(ActionError) { try await runner.shutdown() }
}

/// 创建实例时就失败。
final class Broken: Component {
    static var owners: [Owner] = []
    nonisolated static let manifest = ComponentManifest(id: "t.broken", title: "坏", enabledByDefault: true, actions: [ActionDescriptor(id: "broken", title: "坏")])
    init(context: ComponentContext) throws(ActionError) { Self.owners.append(context.owner); throw .failed(.internalError, "打不开") }
    func perform(_ call: Invocation) async throws(ActionError) -> Content { .empty }
    func shutdown() async throws(ActionError) {}
}

@MainActor @Suite(.serialized) struct 插件运行时 {
    let bench: Bench, gate = Gate()
    init() { One.script = Script(); Two.script = Script(); bench = Bench(plugin: "t", One.self, Two.self) }

    func item(_ title: String, _ source: ContentSource = ContentSource()) -> UnsavedItem {
        UnsavedItem(id: source.current, title: title) { () throws(ActionError) in }
    }

    @Test func 总开关关闭再打开恢复原选择() async throws {
        #expect(bench.runtime.switches.enabled == ["t.one"])            // 首次按默认
        try bench.runtime.enable(["t.two"])
        try await bench.runtime.disable(["t.one"])
        try await bench.runtime.disable(plugin: "t")
        #expect(bench.runtime.switches.enabled.isEmpty)
        #expect(try bench.runtime.enable(plugin: "t") && bench.runtime.switches.enabled == ["t.two"])
        try await bench.runtime.disable(["t.two"])                      // 逐个关掉最后一个
        #expect(try bench.runtime.enable(plugin: "t") && bench.runtime.switches.enabled == ["t.one"])   // 按首次处理
        #expect(One.script.created == 0 && Two.script.created == 0)     // 开关本身不创建实例
    }

    @Test func 未保存项一次问完_漏答或取消则整个插件保持原状() async throws {
        try bench.runtime.enable(["t.two"])
        try await bench.run("one"); try await bench.run("two")
        var shutdowns = 0
        One.script.unsaved = [item("画布")]; Two.script.unsaved = [item("贴图"), item("贴图")]
        One.script.shutdown = { shutdowns += 1 }
        var counts: [Int] = []
        bench.runtime.askUnsaved = { items in
            counts.append(items.count)
            return counts.count == 1 ? nil : [items[0].item.id: .discard]   // 先取消；再来一次只答一项
        }
        for _ in 0..<2 { await #expect(throws: ActionError.cancelled) { try await bench.runtime.disable(plugin: "t") } }
        #expect(counts == [3, 3] && shutdowns == 0)
        #expect(bench.runtime.state(of: "t.one") == .live && bench.runtime.state(of: "t.two") == .live)
    }

    @Test func 询问期间内容又改了会重新询问() async throws {
        try await bench.run("one")
        let canvas = ContentSource()
        One.script.unsaved = [item("画布", canvas)]
        var asked = 0
        bench.runtime.askUnsaved = { items in
            asked += 1
            if asked == 1 { canvas.advance(); One.script.unsaved = [item("画布", canvas)] }
            return [items[0].item.id: .discard]
        }
        try await bench.runtime.disable(["t.one"])
        #expect(asked == 2)
    }

    /// 询问和保存期间窗口照常可用（SES-04：已完成的不重复执行）。
    @Test func 用户自己存好或关掉的_不会再存一次() async throws {
        try await bench.run("one")
        var saved: [String] = []
        func item(_ title: String, then: @escaping () -> Void = {}) -> UnsavedItem {
            UnsavedItem(id: ContentSource().current, title: title) { () throws(ActionError) in
                saved.append(title); One.script.unsaved.removeAll { $0.title == title }; then()
            }
        }
        // 存甲时用户顺手存了丙；询问时已经存了乙、关掉了丁。
        One.script.unsaved = [item("甲") { One.script.unsaved.removeAll { $0.title == "丙" } }, item("乙"), item("丙"), item("丁"), item("戊")]
        bench.runtime.askUnsaved = { items in
            try? await items[1].item.save()
            One.script.unsaved.removeAll { $0.title == "丁" }
            return Dictionary(uniqueKeysWithValues: items.map { ($0.item.id, .save) })
        }
        try await bench.runtime.disable(["t.one"])
        #expect(saved == ["乙", "甲", "戊"] && bench.runtime.state(of: "t.one") == .off)
    }

    @Test func 声称存好却仍未保存_按失败处理_不丢内容() async throws {
        try await bench.run("one")
        var shutdowns = 0
        One.script.unsaved = [item("画布")]; One.script.shutdown = { shutdowns += 1 }
        bench.answer(.save)
        await #expect(throws: ActionError.failed(.file, "「画布」没有保存成功")) { try await bench.runtime.disable(["t.one"]) }
        await #expect(throws: ActionError.failed(.file, "「画布」没有保存成功")) { try await bench.runtime.prepareToQuit() }
        #expect(bench.runtime.state(of: "t.one") == .live && bench.runtime.switches.enabled == ["t.one"] && shutdowns == 0)
    }

    @Test func 询问未决时不接受第二次停用() async throws {
        try await bench.run("one")
        One.script.unsaved = [item("画布")]
        var asked = 0
        bench.runtime.askUnsaved = { [gate] _ in asked += 1; if asked == 1 { await gate.wait() }; return nil }   // 不该有的第二次不等，免得测试卡住
        let first = Task { try? await bench.runtime.disable(["t.one"]) }
        #expect(await eventually { gate.arrivals == 1 })
        await #expect(throws: ActionError.busy("t.one", nil)) { try await bench.runtime.disable(plugin: "t") }
        #expect(asked == 1 && bench.runtime.state(of: "t.one") == .live)
        gate.open(); await first.value
    }

    @Test func 组件自己要丢内容时同样先问_问完仍在运行() async throws {
        try await bench.run("one")
        var saved = 0, asked = 0
        func draft() -> UnsavedItem { UnsavedItem(id: ContentSource().current, title: "画布") { () throws(ActionError) in saved += 1; One.script.unsaved = [] } }
        bench.runtime.askUnsaved = { _ in asked += 1; return nil }
        try await bench.runtime.settleUnsaved(of: "t.one")
        #expect(asked == 0)                                             // 没有未保存的就不问
        One.script.unsaved = [draft()]
        await #expect(throws: ActionError.cancelled) { try await bench.runtime.settleUnsaved(of: "t.one") }
        #expect(asked == 1 && saved == 0)
        bench.answer(.discard); try await bench.runtime.settleUnsaved(of: "t.one")
        #expect(saved == 0 && One.script.unsaved.count == 1)            // 丢不丢由组件自己接着做
        bench.answer(.save); try await bench.runtime.settleUnsaved(of: "t.one")
        #expect(saved == 1 && bench.runtime.state(of: "t.one") == .live && bench.runtime.switches.enabled.contains("t.one"))
        // 正在问时不接受停用，也不再问第二遍；问完照常能停。
        One.script.unsaved = [draft()]
        asked = 0
        bench.runtime.askUnsaved = { [gate] _ in asked += 1; if asked == 1 { await gate.wait() }; return nil }
        let first = Task { try? await bench.runtime.settleUnsaved(of: "t.one") }
        #expect(await eventually { gate.arrivals == 1 })
        await #expect(throws: ActionError.busy("t.one", nil)) { try await bench.runtime.disable(["t.one"]) }
        await #expect(throws: ActionError.busy("t.one", nil)) { try await bench.runtime.settleUnsaved(of: "t.one") }
        gate.open(); await first.value
        bench.answer(.discard); try await bench.runtime.disable(["t.one"])
    }

    @Test func 退出询问期间不接受停用与重新释放() async throws {
        try bench.runtime.enable(["t.two"])
        try await bench.run("one"); try await bench.run("two")
        One.script.unsaved = [item("画布")]
        var fails = true
        Two.script.shutdown = { () throws(ActionError) in if fails { throw .failed(.internalError, "关不掉") } }
        await #expect(throws: ActionError.failed(.release, "关不掉")) { try await bench.runtime.disable(["t.two"]) }
        var asked = 0
        bench.runtime.askUnsaved = { [gate] _ in asked += 1; if asked == 1 { await gate.wait() }; return nil }
        let quit = Task { try? await bench.runtime.prepareToQuit() }
        #expect(await eventually { gate.arrivals == 1 })
        fails = false
        await #expect(throws: ActionError.busy(nil, nil)) { try await bench.runtime.disable(["t.one"]) }
        await #expect(throws: ActionError.busy("t.two", nil)) { try await bench.runtime.release("t.two") }
        gate.open(); await quit.value
        try await bench.runtime.release("t.two")                        // 取消退出后照常可用
        #expect(bench.runtime.state(of: "t.two") == .off && bench.runtime.state(of: "t.one") == .live)
    }

    @Test func 重新释放还没结束时不能退出() async throws {
        try await bench.run("one")
        One.script.shutdown = { () throws(ActionError) in throw .failed(.internalError, "关不掉") }
        await #expect(throws: ActionError.failed(.release, "关不掉")) { try await bench.runtime.disable(["t.one"]) }
        One.script.shutdown = { [gate] in await gate.wait() }
        let retry = Task { try? await bench.runtime.release("t.one") }
        #expect(await eventually { gate.arrivals == 1 })
        await #expect(throws: ActionError.busy(nil, nil)) { try await bench.runtime.prepareToQuit() }
        gate.open(); await retry.value
        try await bench.runtime.prepareToQuit()
    }

    @Test func 清理出错可以重新释放_期间总开关也打不开() async throws {
        let fails = Mutex(true)
        var hold: Hold?
        One.script.perform = { [bench] _, owner in
            hold = bench.ledger.hold(label: "临时文件", for: owner) { if fails.withLock({ $0 }) { throw ActionError.stale } }
            return .empty
        }
        One.script.shutdown = { hold?.release() }
        try await bench.run("one")
        await #expect(throws: ActionError.failed(.release, "仍占用：临时文件")) { try await bench.runtime.disable(plugin: "t") }
        #expect(throws: ActionError.busy("t.one", nil)) { try bench.runtime.enable(plugin: "t") }
        #expect(bench.runtime.switches.enabled.isEmpty && bench.runtime.state(of: "t.one") == .releaseFailed("仍占用：临时文件"))
        fails.withLock { $0 = false }
        try await bench.runtime.release("t.one")
        #expect(bench.runtime.state(of: "t.one") == .off && bench.ledger.entries().isEmpty)
        #expect(try bench.runtime.enable(plugin: "t") && One.script.created == 1)
    }

    @Test func 后台线程上还在清理时等它做完() async throws {
        // 宽限放宽，免得机器忙时误判。
        let bench = Bench([PluginManifest(id: "t", title: "t", components: [One.manifest])], types: [One.self], grace: .seconds(10))
        One.script.perform = { [bench] _, owner in
            let hold = bench.ledger.hold(label: "图像", for: owner) { Thread.sleep(forTimeInterval: 0.1) }
            One.script.shutdown = {
                Thread.detachNewThread { hold.release() }
                #expect(await eventually { bench.ledger.entries(of: "t.one").first?.stage == .cleaning })
            }
            return .empty
        }
        try await bench.run("one")
        try await bench.runtime.disable(["t.one"])
        #expect(bench.ledger.entries().isEmpty && bench.runtime.state(of: "t.one") == .off)
    }

    @Test func 创建失败的实例身份立即作废() async throws {
        Broken.owners = []
        let bench = Bench(plugin: "t", Broken.self)
        for _ in 0..<2 { await #expect(throws: ActionError.failed(.internalError, "打不开")) { try await bench.run("broken") } }
        #expect(Broken.owners.map(\.epoch) == [1, 2] && Broken.owners.allSatisfy { !$0.isActive })
        #expect(bench.runtime.state(of: "t.broken") == .idle)
    }

    @Test func 卡住的调用只算在自己头上_同批其他组件照常放干净() async throws {
        try bench.runtime.enable(["t.two"])
        try await bench.run("two")
        var closed: [String] = []
        One.script.shutdown = { closed.append("one") }; Two.script.shutdown = { closed.append("two") }
        One.script.perform = { [gate] _, _ in await gate.wait(); return .empty }                    // 不响应取消
        let late = try bench.router.start(Invocation(action: "one", source: .menu))
        #expect(await eventually { gate.arrivals == 1 })
        await #expect(throws: ActionError.failed(.release, "仍有操作没有结束")) { try await bench.runtime.disable(plugin: "t") }
        #expect(bench.runtime.state(of: "t.one") == .releaseFailed("仍有操作没有结束") && bench.runtime.state(of: "t.two") == .off)
        #expect(Set(closed) == ["one", "two"])                          // 卡住的那个也先把窗口关了
        #expect(throws: ActionError.busy("t.one", nil)) { try bench.runtime.enable(["t.one"]) }      // 禁止并存第二份
        gate.open()
        #expect(await late.value == .failure(.disabled("t.one")))
        try await bench.runtime.release("t.one")
        #expect(bench.runtime.state(of: "t.one") == .off)
    }

    @Test func 收尾超时也报释放失败_重试先等上一次() async throws {
        try await bench.run("one")
        var running = 0, most = 0, calls = 0
        One.script.shutdown = { [gate] in calls += 1; running += 1; most = max(most, running); await gate.wait(); running -= 1 }
        await #expect(throws: ActionError.failed(.release, "收尾没有结束")) { try await bench.runtime.disable(["t.one"]) }
        await #expect(throws: ActionError.failed(.release, "收尾没有结束")) { try await bench.runtime.release("t.one") }
        #expect(calls == 1)
        gate.open()
        try await bench.runtime.release("t.one")
        #expect(calls == 2 && most == 1 && bench.runtime.state(of: "t.one") == .off)
    }

    @Test func 没停干净时再次停用不报成功() async throws {
        try await bench.run("one")
        One.script.shutdown = { [gate] in await gate.wait() }
        let first = Task { try? await bench.runtime.disable(["t.one"]) }
        #expect(await eventually { gate.arrivals == 1 })
        await #expect(throws: ActionError.busy("t.one", nil)) { try await bench.runtime.disable(["t.one"]) }
        await #expect(throws: ActionError.busy("t.one", nil)) { try await bench.runtime.release("t.one") }
        await first.value
        await #expect(throws: ActionError.failed(.release, "收尾没有结束")) { try await bench.runtime.disable(["t.one"]) }
        gate.open()
        try await bench.runtime.release("t.one")
        try await bench.runtime.disable(["t.one"])                      // 已经停干净，正常返回
    }

    @Test func 退出_询问期间新开的组件也会问到_收尾期间不再受理() async throws {
        try bench.runtime.enable(["t.two"])
        try await bench.run("one")
        One.script.unsaved = [item("画布")]
        var asked: [ComponentID] = []
        bench.runtime.askUnsaved = { [bench] items in
            asked += items.map(\.component)
            if asked.count == 1 { Two.script.unsaved = [item("贴图")]; _ = try? await bench.run("two") }
            return Dictionary(uniqueKeysWithValues: items.map { ($0.item.id, .discard) })
        }
        One.script.shutdown = { [gate] in await gate.wait() }
        let quit = Task { try? await bench.runtime.prepareToQuit() }
        #expect(await eventually { gate.arrivals == 1 })
        #expect(asked == ["t.one", "t.two"])
        #expect(throws: ActionError.disabled("t.two")) { try bench.router.start(Invocation(action: "two", source: .menu)) }
        gate.open(); await quit.value
        #expect(bench.instance(One.self) == nil && bench.instance(Two.self) == nil)
        #expect(bench.runtime.switches.enabled == ["t.one", "t.two"])   // 退出不改开关
    }

    @Test func 退出被取消则一切照旧() async throws {
        try await bench.run("one")
        One.script.unsaved = [item("画布")]
        bench.answer(nil)
        await #expect(throws: ActionError.cancelled) { try await bench.runtime.prepareToQuit() }
        try await bench.run("one")
        #expect(One.script.created == 1)
    }

    @Test func 没放干净就停在释放失败_重试仍是原实例() async throws {
        try await bench.run("one")
        var leak: Hold? = bench.ledger.hold(label: "麦克风", for: Owner(component: "t.one", ledger: bench.ledger))
        await #expect(throws: ActionError.failed(.release, "仍占用：麦克风")) { try await bench.runtime.disable(["t.one"]) }
        #expect(bench.runtime.state(of: "t.one") == .releaseFailed("仍占用：麦克风"))
        #expect(throws: ActionError.busy("t.one", nil)) { try bench.runtime.enable(["t.one"]) }
        leak?.release(); leak = nil
        try await bench.runtime.release("t.one")
        try bench.runtime.enable(["t.one"])
        #expect(One.script.created == 1 && bench.runtime.state(of: "t.one") == .idle)
    }

    @Test func 开关十次_重启后保留_升级不重套默认() async throws {
        var saved = SwitchBook()
        bench.runtime.persist = { saved = $0 }
        for _ in 0..<10 { try await bench.runtime.disable(["t.one"]); try bench.runtime.enable(["t.one"]) }
        try await bench.runtime.disable(["t.one"]); try bench.runtime.enable(["t.two"])
        let data = try JSONEncoder().encode(saved)
        let restarted = Bench(plugin: "t", One.self, Two.self, switches: try JSONDecoder().decode(SwitchBook.self, from: data))
        #expect(restarted.runtime.switches.enabled == ["t.two"])
    }

    @Test func 恢复启动只剩宿主动作() async throws {
        let safe = Bench([PluginManifest(id: "t", title: "t", components: [One.manifest])], types: [One.self], recovering: true)
        #expect(safe.router.actions(for: .empty, from: .menu).map(\.id) == ["host.settings"])
        try await safe.run("host.settings")
        #expect(One.script.created == 0)
    }

    @Test func 单项偏好损坏不影响其他项_原数据保留() throws {
        let scratch = ScratchDefaults(); defer { withExtendedLifetime(scratch) {} }
        let vault = PreferenceVault(defaults: scratch.defaults)
        try vault.preferences("a", version: 1).save([1, 2]); try vault.preferences("b", version: 1).save("好")
        #expect(throws: ActionError.self) { try vault.preferences("a", version: 1).load(String.self) { _, _ in "" } }
        #expect(vault.damaged == ["a"] && !vault.hasBackup("a"))
        #expect(try vault.preferences("a", version: 1).load([Int].self) { _, _ in [] } == [1, 2])
        #expect(try vault.preferences("b", version: 2).load(String.self) { old, _ in "从 \(old) 迁移" } == "从 1 迁移")
    }

    /// 迁移失败、或装回旧版读到新版数据，随后又保存：原数据另存，不被覆盖。
    @Test(arguments: [1, 3]) func 读取失败后再保存_原数据仍在(oldVersion: Int) throws {
        let scratch = ScratchDefaults(); defer { withExtendedLifetime(scratch) {} }
        let defaults = scratch.defaults
        try PreferenceVault(defaults: defaults).preferences("a", version: oldVersion).save("珍贵")
        let original = try #require(defaults.data(forKey: "preferences.a"))
        let vault = PreferenceVault(defaults: defaults), item = vault.preferences("a", version: 2)
        #expect(throws: ActionError.self) { try item.load([Int].self) { _, _ in throw ActionError.stale } }
        try item.save([7]); try item.save([8])
        #expect(defaults.data(forKey: "preferences-backup.a") == original && vault.damaged.isEmpty && vault.hasBackup("a"))
        #expect(try item.load([Int].self) { _, _ in [] } == [8])
        vault.reset("a")
        #expect(!vault.hasBackup("a") && defaults.data(forKey: "preferences.a") == nil)
    }
}
