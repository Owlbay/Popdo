import Contracts
import CoreGraphics
import Foundation
import Synchronization
import Testing
import ToolkitTestSupport

/// 只写老要求的组件，新要求全靠默认实现。
@MainActor private final class Old: Component {
    nonisolated static let manifest = ComponentManifest(id: "old", title: "旧", enabledByDefault: true, actions: [ActionDescriptor(id: "old.go", title: "执行")])
    init(context: ComponentContext) throws(ActionError) {}
    func perform(_ call: Invocation) async throws(ActionError) -> Content { .empty }
    func shutdown() async throws(ActionError) {}
}
@MainActor private final class Finder: SearchProviding {
    nonisolated static let manifest = ComponentManifest(id: "finder", title: "查找", enabledByDefault: true, actions: [], sources: [.init(id: "files", title: "文件", order: 20)])
    init() {}
    init(context: ComponentContext) throws(ActionError) {}
    func perform(_ call: Invocation) async throws(ActionError) -> Content { .empty }
    func shutdown() async throws(ActionError) {}
    func search(_ source: String, _ request: SearchRequest, update: @escaping @MainActor (SearchBatch) -> Void) -> Task<Void, Never>? {
        update(SearchBatch(items: [], isFinal: true)); return nil
    }
}
/// 命令中心与运行时的旧实现：只写老要求。记下发起的调用，答案由测试给。
@MainActor private final class Center: CommandCenter, ComponentHost {
    let catalog: Catalog, changes = ChangeSignal()
    var calls: [Invocation] = [], result: Result<Content, ActionError> = .success(.empty), off: Set<ComponentID> = [], live: (any Component)?
    init(_ components: [ComponentManifest] = []) {
        catalog = Catalog(host: FakeHostComponent.manifest, plugins: [PluginManifest(id: "p", title: "插件", components: components)])
    }
    func availability(of action: ActionID, kind: Content.Kind?, from entry: EntryID) -> ActionError? { nil }
    func actions(for kind: Content.Kind, target: ScreenTarget?, from entry: EntryID) -> [ActionDescriptor] { [] }
    var sessions: [Session] { [] }
    func start(_ call: Invocation) throws(ActionError) -> Task<Result<Content, ActionError>, Never> { calls.append(call); return Task { [result] in result } }
    func control(_ control: SessionControl, session: InvocationID) {}
    func cancel(_ session: InvocationID) {}
    func admission(of component: ComponentID) -> ActionError? { off.contains(component) ? .disabled(component) : nil }
    func liveInstance(of component: ComponentID) -> (any Component)? { live }
    func activate(_ component: ComponentID) throws(ActionError) -> (any Component, Owner) { throw .stale }
}

@Suite struct 标题去掉省略号 {
    @Test func 只去末尾的一个_三个点也认() {
        for (title, bare) in [("清除…", "清除"), ("Clear…", "Clear"), ("Clear...", "Clear"), ("录屏", "录屏"), ("甲…乙", "甲…乙"), ("v1.", "v1."), ("…", ""), ("", "")] {
            #expect(title.withoutEllipsis == bare, "\(title)")
        }
    }
}

@MainActor @Suite struct 契约只增不改 {
    @Test func 旧写法照样能编译_新字段都是默认值() {
        let action = ActionDescriptor(id: "a.go", version: 1, formerIDs: [], title: "执行", aliases: [], symbol: "bolt", accepts: [.empty], produces: [.empty],
                                      triggers: [.press], placement: .init(.more, 100), suggestedKey: nil)
        #expect(action.failureTitle == nil && action.entryTitles.isEmpty && !action.prefersHold && !action.staysInSelection && !action.isToggle)
        #expect(ActionDescriptor.Placement(.primary, 1, .markup).section == 0)
        let manifest = ComponentManifest(id: "a", title: "甲", summary: "", enabledByDefault: true, actions: [action], optional: [], provides: [], permissions: [:],
                                         background: nil, storedData: ["历史"], settingsVersion: 1, symbol: "")
        #expect(manifest.surfaces.isEmpty && !manifest.isShared && manifest.resume == nil && manifest.data.isEmpty)
        #expect(manifest.scopeTitles.isEmpty && manifest.optionalPermissions.isEmpty && manifest.sources.isEmpty)
        let holding = Holding(title: "隐藏的贴图", symbol: "pin", count: 3, action: "a.go")
        #expect(holding.detail == nil && holding.more.isEmpty)
        let status = SessionStatus("进行中", fraction: 0.5, paused: true)
        #expect(status.clock == nil && !status.isFinishing && !status.isRestart)
        #expect(!SearchResult.Action(id: "a", title: "打开", symbol: "arrow.up", effect: .rewrite(text: "", tokens: [])).startsGroup)
        UnsavedItem(id: ContentSource().current, title: "图", save: {}).reveal()
        let key = ActionDescriptor.fixedKey("a.key", "复制", in: "窗口", KeyCombo(8, .command))
        #expect(key.aliases.isEmpty && key.keyGroup == nil && action.keyGroup == nil && Question.Choice(label: "保存", options: [], selected: "").row == nil)
        #expect(Invocation(action: "a.go", source: .menu, input: .empty, version: nil, target: nil).trigger == nil)
        #expect(contractVersion == 1)
    }

    @Test func 旧组件与旧的命令中心不改也遵守新协议() throws {
        let old = try Old(context: ComponentContext(owner: Ledger().host) { _ in nil }), center = Center([Old.manifest])
        let context = SettingsBench(center).context!
        #expect(old.activities.isEmpty && Old.wantsResume(ResumeProbe(preferences: context.preferences) { _ in nil }))
        #expect((center as any ComponentHost).type(of: "old") == nil)
        let commands: any CommandCenter = center, request = SearchRequest(session: UUID(), text: "合同")
        #expect(commands.holdings.isEmpty && commands.activities.isEmpty && commands.searchSources.isEmpty && commands.liftSearch("files", "合同") == nil)
        #expect(commands.search("files", request) { _ in Issue.record("没有来源就不该有答复") } == nil)
        commands.searchEnded(request.session)
    }

    @Test func 搜索来源只写查询一项即可() {
        var batches: [SearchBatch] = []
        let finder: any SearchProviding = Finder(), request = SearchRequest(session: UUID(), text: "合同")
        #expect(finder.search("files", request) { batches.append($0) } == nil && batches.first?.isFinal == true)
        #expect(Finder.lift("files", "in:文稿 合同") == nil)
        finder.searchEnded(request.session)
    }

    /// 本文件在另一个模块里：少写一个公开构造器，这里就编译不过。
    @Test func 新的公开结构体别的模块都能构造() {
        let clock = SessionClock(elapsed: .seconds(3), runningSince: .now)
        #expect(SessionClock().elapsed == .zero && SessionStatus("正在录屏", clock: clock).clock == clock)
        let activity = Activity(id: "scan", title: "建立索引", symbol: "folder", detail: "3 个目录", fraction: 0.3, state: .deferred(.thermal), control: "a.pause")
        #expect(activity != Activity(id: "scan", title: "建立索引", symbol: "folder", state: .attention("目录不见了")))
        let question = Question(title: "清除？", detail: "不能恢复", rows: [.init(symbol: "lock", title: "只在本机", text: "不上传")],
                                choice: .init(label: "保留", options: [.init(id: "30", title: "30 天")], selected: "30"),
                                buttons: [.init(id: "ok", title: "清除", role: .destructive), .init(id: "no", title: "取消", role: .cancel), .init(id: "more", title: "更多")])
        #expect(question.buttons.map(\.id) == ["ok", "no", "more"] && Question(title: "好？", buttons: []).choice == nil)
        #expect(Answer(button: "ok", choice: "30") != Answer(button: "ok"))
        let notice = Notice(title: "已复制", detail: "3 行", tone: .done, place: .near(CGRect(x: 1, y: 2, width: 3, height: 4)), button: "撤销", stays: true, key: "copy")
        #expect(notice.stays && Notice(title: "已复制").key == nil && !Notice(title: "已复制").stays)
        #expect(DataDeclaration(kind: .content, title: "历史", clear: "a.clear") != DataDeclaration(kind: .recovery, title: "片段", recover: "a.recover"))
        #expect(DataClass.allCases.map(\.rawValue) == ["content", "cache", "recovery"])        // 就是目录名，不能改
        #expect(FilePick(kind: .file(["public.pdf"]), message: "选一个").message != FilePick(kind: .folder).message)
        #expect(RevealTarget.feature("p", anchor: "目录") != .feature("p") && RevealTarget.services() == .services(purpose: nil))
        #expect(RevealTarget.addService(purpose: "translate") == .addService(purpose: "translate", kinds: []) && RevealTarget.addService(purpose: "translate") != .services(purpose: "translate"))
        let action = SearchResult.Action(id: "open", title: "打开", symbol: "arrow.up", key: KeyCombo(36), failureTitle: "没有打开", effect: .rewrite(text: "", tokens: [
            SearchToken(id: "t", source: "files", title: "合同", symbol: "folder", value: "dir:合同")]))
        let item = SearchResult(id: "1", title: "合同", icon: .symbol("doc"), subtitle: "文稿", origin: "文件", level: 0, shortcut: "⌘K",
                                accessories: [.text("今天"), .tag("正文"), .symbol("lock", name: "只读"), .button("去开启")], isDimmed: true, unavailable: "没有连接",
                                preview: .init(file: nil, details: [.init(label: "大小", value: "1 KB")]), quickLook: nil, details: [], actions: [action])
        let batch = SearchBatch(items: [item], isFinal: true, notices: [SearchNotice(id: "n", text: "目录不见了", button: action)],
                                controls: [SearchControl(id: "body", title: "正文", isOn: true) {}], status: "正在查正文", emptyActions: [action], failure: .stale)
        #expect(batch.items.first?.actions.first?.id == "open" && batch.failure == .stale && SearchBatch(items: [], isFinal: false).notices.isEmpty)
        #expect(SearchSourceDescriptor(id: "files", title: "文件", order: 20, understandsTokens: true) != .init(id: "files", title: "文件", order: 20))
        #expect(ActionDescriptor.Placement(.more, 1, section: 2) != .init(.more, 1) && FailureCode.told.rawValue == "told")
        #expect(Invocation(action: "a.go", source: .hotkey, trigger: .hold).trigger == .hold)
        #expect(Holding(title: "历史", symbol: "clock", count: 0, action: "a.go", detail: "正在记录", more: ["a.pause"]).more == ["a.pause"] && Holding(title: "", symbol: "", count: 0, action: "a.go").menu == nil)
        #expect(SessionStatus("正在整理", isFinishing: true).isFinishing && SessionStatus("", isRestart: true).isRestart && SearchResult.Action(id: "a", title: "固定", symbol: "pin", startsGroup: true, effect: .rewrite(text: "", tokens: [])).startsGroup)
        let key = ActionDescriptor.fixedKey("a.key", "复制", in: "窗口", KeyCombo(8, .command), isListed: false, aliases: ["拷贝"])
        #expect(key.aliases == ["拷贝"] && !key.isListed && key.entries.isEmpty)
        var opened = false
        UnsavedItem(id: ContentSource().current, title: "图", save: {}, reveal: { opened = true }).reveal(); #expect(opened)
    }

    @Test func 能力钥匙与入口常量() {
        #expect([Capability.prompts.id, Capability.notices.id, Capability.files.id, Capability.reveal.id, Capability.shortcuts.id, Capability.permissions.id, Capability.dataFolder.id, Capability.unsaved.id]
            == ["host.prompts", "host.notices", "host.files", "host.reveal", "host.shortcuts", "host.permissions", "host.dataFolder", "host.unsaved"])
        #expect([EntryID.resultPanel, .pipeline, .settings, .resume] == ["resultPanel", "pipeline", "settings", "resume"] && EntryID.reserved.count == 14 && EntryID.pinInline == "pinInline" && EntryID.captured == "captured")
    }

    @Test func 组合键的显示文字() {
        let key = KeyCombo(36, [.command, .control])
        #expect(key.displayText == "⌃⌘⏎" && key.spokenText == "Control Command 回车" && key.keyText == "⏎")
        #expect(key.isNamedKey && key.searchNames.isSuperset(of: ["⏎", "回车", "return"]) && !KeyCombo(38).isNamedKey)
    }

    @Test func 内容版本分得清改过与关了() {
        let source = ContentSource(), first = source.current, second = source.advance()
        #expect(!first.isCurrent && !first.isClosed && first.sharesSource(with: second) && !first.sharesSource(with: ContentSource().current))
        source.close()
        #expect(second.isClosed && first.isClosed && first.sharesSource(with: source.current))
    }
}

@Suite struct 目录里的新字段 {
    static func catalog(_ components: ComponentManifest...) -> Catalog {
        Catalog(host: 目录.host, plugins: [PluginManifest(id: "p", title: "插件", components: components)])
    }

    @Test func 保留入口写不进自有入口_组件与动作照常登记() {
        let bad = ComponentManifest(id: "bad", title: "冒名", enabledByDefault: true, actions: [ActionDescriptor(id: "bad.go", title: "执行")],
                                    surfaces: [.intake, "bad.own", .menu, .settings])
        let good = ComponentManifest(id: "good", title: "正常", enabledByDefault: true, actions: [], surfaces: ["good.bar"])
        let catalog = Self.catalog(bad, good)
        #expect(catalog.surfaces == ["bad.own", "good.bar"] && catalog.component("bad")?.surfaces == ["bad.own"])
        #expect(catalog.plugins[0].components.first { $0.id == "bad" }?.surfaces == ["bad.own"])
        #expect(catalog.conflicts.map(\.id) == ["intake", "menu", "settings"] && catalog.conflicts.allSatisfy { $0.reason == .reservedID && $0.sources == ["p/冒名"] })
        #expect(catalog.action("bad.go") != nil && catalog.owner(of: "bad.go") == "bad")
        // 十四个常量一个都写不进去。
        let all = Self.catalog(ComponentManifest(id: "all", title: "全写", enabledByDefault: true, actions: [], surfaces: Array(EntryID.reserved)))
        #expect(all.surfaces.isEmpty && all.conflicts.count == 14)
    }

    @Test func 几个组件写同一个保留入口_合成一条_与声明次序无关() {
        let bad = ["a", "b", "c", "d"].map { ComponentManifest(id: ComponentID($0), title: $0, enabledByDefault: true, actions: [], surfaces: [.menu, .menu, .intake]) }
        let catalog = Catalog(host: 目录.host, plugins: [PluginManifest(id: "p", title: "插件", components: bad)])
        #expect(catalog.conflicts.map(\.id) == ["intake", "menu"])
        #expect(catalog.conflicts.allSatisfy { $0.reason == .reservedID && $0.sources == ["p/a", "p/b", "p/c", "p/d"] })
        #expect(Catalog(host: 目录.host, plugins: [PluginManifest(id: "p", title: "插件", components: bad.reversed())]).conflicts == catalog.conflicts)
    }

    @Test func 旧动作编号换成现在的() {
        let catalog = Self.catalog(ComponentManifest(id: "a", title: "甲", enabledByDefault: true, actions: [
            ActionDescriptor(id: "a.new", formerIDs: ["a.old", "a.other"], title: "新"), ActionDescriptor(id: "a.other", title: "别的"),
        ]))
        #expect(catalog.currentID(for: "a.old") == "a.new" && catalog.currentID(for: "a.new") == "a.new" && catalog.currentID(for: "没有") == nil)
        #expect(catalog.currentID(for: "a.other") == "a.other")        // 现在还在用的编号优先于别人的旧编号
    }
}

@MainActor @Suite struct 账本与身份 {
    let ledger = Ledger()

    @Test func 占用增减合并成一次通知() async {
        var sent = 0
        let token = ledger.changes.observe { #expect(Thread.isMainThread); sent += 1 }
        let holds = (0..<20).map { ledger.hold(label: "\($0)", for: ledger.host) }
        #expect(sent == 0)                                              // 不在增减的当场发
        #expect(await eventually { sent == 1 })
        holds.forEach { $0.release() }
        #expect(await eventually { sent == 2 } && ledger.entries().isEmpty)
        token.cancel()
    }

    @Test func 后台线程放手也在主线程通知() async throws {
        var sent = 0
        let hold = ledger.hold(label: "图", for: ledger.host), other = try hold.shared(with: ledger.host)
        let token = ledger.changes.observe { #expect(Thread.isMainThread); sent += 1 }
        #expect(await eventually { sent == 1 })
        await Task.detached { hold.release(); other.release() }.value
        #expect(await eventually { sent >= 2 } && ledger.entries().isEmpty)
        await withTaskGroup(of: Void.self) { group in
            for _ in 0..<200 { group.addTask { [ledger] in ledger.hold(label: "并发", for: ledger.host).release() } }
        }
        let before = sent
        ledger.hold(label: "最后一次", for: ledger.host).release()
        #expect(await eventually { sent > before })                     // 并发之后没有卡在「已经排队」上
        token.cancel()
    }

    @Test func 作废时通知一次_晚到的立即通知_结束后不再通知() {
        let (owner, end) = ledger.hostLease()
        var told = 0, cancelled = 0, late = 0
        let kept = owner.onRevoke { told += 1 }, dropped = owner.onRevoke { cancelled += 1 }
        dropped.cancel()
        _ = owner.onRevoke { cancelled += 1 }                           // 凭据没留住，等于没订阅
        end(); end()
        #expect(told == 1 && cancelled == 0 && !owner.isActive && kept.isActive)
        let after = owner.onRevoke { late += 1 }
        #expect(late == 1)
        after.cancel(); end()
        #expect(late == 1 && told == 1)
    }

    @Test func 后台线程作废不崩_仍在主线程通知() async {
        let (owner, end) = ledger.hostLease()
        var told = 0
        let token = owner.onRevoke { #expect(Thread.isMainThread); told += 1 }
        await Task.detached { end() }.value
        #expect(await eventually { told == 1 } && token.isActive)
        let body: @MainActor @Sendable () -> Void = { told += 1 }
        let late = await Task.detached { owner.onRevoke(body) }.value
        #expect(await eventually { told == 2 } && late.isActive)
    }

    @Test func 作废通知里取消另一份_那一份不再通知() {
        // 先后次序不定，两份互相取消：不论谁先，都只该通知一份。
        for _ in 0..<20 {
            let (owner, end) = ledger.hostLease()
            var told = 0, first: Subscription?, second: Subscription?
            first = owner.onRevoke { told += 1; second?.cancel() }
            second = owner.onRevoke { told += 1; first?.cancel() }
            end()
            #expect(told == 1)
            (first, second) = (nil, nil)
        }
    }

    @Test func 通知里握着同一位的另一份凭据_取消时不崩() {
        final class Box: Sendable { let token: Subscription; init(_ token: Subscription) { self.token = token } }
        let (owner, end) = ledger.hostLease()
        var told = 0
        let token = { let box = Box(owner.onRevoke { told += 1 }); return owner.onRevoke { _ = box; told += 1 } }()
        token.cancel(); end()
        #expect(told == 0)
    }

    @Test func 作废通知排队期间取消_不再通知() async {
        let (owner, end) = ledger.hostLease(), queued = DispatchSemaphore(value: 0)
        var told = 0
        let token = owner.onRevoke { told += 1 }
        Thread.detachNewThread { end(); queued.signal() }
        Self.block(on: queued)                                          // 主线程一直没让出，通知还排着
        token.cancel()
        // 已经作废后才在后台订阅的那一份，同样排着队就被取消。
        let body: @MainActor @Sendable () -> Void = { told += 1 }, late = Mutex<Subscription?>(nil)
        Thread.detachNewThread { let token = owner.onRevoke(body); late.withLock { $0 = token }; queued.signal() }
        Self.block(on: queued)
        late.withLock { $0 }?.cancel()
        // 同一个队列里排在它们后面的一份到了，前面的就都执行过了。
        var passed = false
        let pass: @MainActor @Sendable () -> Void = { passed = true }
        let mark = await Task.detached { owner.onRevoke(pass) }.value
        #expect(await eventually { passed } && told == 0 && mark.isActive)
    }
    private static func block(on queued: DispatchSemaphore) { queued.wait() }

    @Test func 重试清理成功也通知() async {
        let isBroken = Mutex(true)
        var sent = 0
        let token = ledger.changes.observe { sent += 1 }
        ledger.hold(label: "临时文件", for: ledger.host) { if isBroken.withLock({ $0 }) { throw ActionError.stale } }.release()
        #expect(await eventually { sent == 1 } && ledger.entries().map(\.stage) == [.cleanupFailed])
        isBroken.withLock { $0 = false }
        #expect(ledger.retryCleanup(of: .host) && ledger.entries().isEmpty)
        #expect(await eventually { sent == 2 })
        token.cancel()
    }

    @Test func 宿主租约各管各的() {
        let first = ledger.hostLease(), second = ledger.hostLease()
        #expect(first.owner.component == .host)
        first.end()
        #expect(!first.owner.isActive && second.owner.isActive && ledger.host.isActive)
        #expect(throws: ActionError.disabled(.host)) { try first.owner.checkActive() }
    }
}

/// 手工拼一个上下文：设置区的规矩不依赖路由认不认得 `.settings`。
@MainActor private final class SettingsBench {
    let center: Center, ledger = Ledger()
    var closed = 0
    private(set) var context: SettingsContext!
    init(_ center: Center, component: ComponentID = "old", services: [CapabilityID: Any] = [:]) {
        self.center = center
        let (owner, end) = ledger.hostLease()
        context = SettingsContext(component: component, preferences: NoPreferences(), prompts: FakePrompts().service(for: owner), reveal: FakeReveal().service(for: owner),
                                  permissions: FakePermissionGate { _ in [:] }.service(for: owner, component: component),
                                  shortcuts: FakeShortcuts().service(for: owner, component: component), center: center, host: center,
                                  folder: { $0 == .cache ? URL(filePath: "/dev/null") : nil }, services: ComponentContext(owner: owner) { services[$0] },
                                  onClose: { [unowned self] in closed += 1; end() })
    }
}
private final class NoPreferences: Preferences {
    func load<V: Decodable>(_ type: V.Type, migrate: (Int, Data) throws -> V) throws(ActionError) -> V? { nil }
    func save<V: Encodable>(_ value: V) throws(ActionError) {}
}

@MainActor @Suite struct 设置区上下文 {
    static let other = ComponentManifest(id: "other", title: "别的", enabledByDefault: true, actions: [ActionDescriptor(id: "other.go", title: "执行")])

    @Test func 按组件区分的五把钥匙不发_其余转给宿主() throws {
        let owner = Ledger().host, curtain = Curtain()
        let offered: [CapabilityID: Any] = [Capability.curtain.id: curtain, Capability.preferences.id: NoPreferences(),
                                           Capability.permissions.id: FakePermissionGate { _ in [:] }.service(for: owner), Capability.shortcuts.id: FakeShortcuts().service(for: owner),
                                           Capability.dataFolder.id: FakeDataFolder().service(for: owner)]
        let bench = SettingsBench(Center([Old.manifest]), services: offered), context = bench.context!
        #expect(try context.service(.curtain) === curtain)
        #expect(throws: ActionError.missing("host.preferences")) { try context.service(.preferences) }
        #expect(throws: ActionError.missing("host.dataFolder")) { try context.service(.dataFolder) }
        #expect(throws: ActionError.missing("host.permissions")) { try context.service(.permissions) }
        #expect(throws: ActionError.missing("host.shortcuts")) { try context.service(.shortcuts) }
        #expect(throws: ActionError.missing("host.handoff")) { try context.service(.handoff) }
        #expect(throws: ActionError.missing("host.clipboard")) { try context.service(.clipboard) }      // 宿主没给的照旧取不到
        context.close()
        #expect(throws: ActionError.disabled(.host)) { try context.service(.curtain) }
        #expect(throws: ActionError.missing("host.preferences")) { try context.service(.preferences) }
    }

    @Test func 只能发起本组件的动作_失败原样抛回() async throws {
        let center = Center([Old.manifest, Self.other]), context = SettingsBench(center).context!
        center.result = .success(.text("好"))
        #expect(try await context.perform("old.go", input: .text("甲")) == .text("好"))
        #expect(center.calls.map(\.action) == ["old.go"] && center.calls.map(\.source) == [.settings] && center.calls[0].input == .text("甲"))
        for foreign: ActionID in ["other.go", "host.settings", "没有"] {
            await #expect(throws: ActionError.notAccepted) { try await context.perform(foreign) }
        }
        #expect(center.calls.count == 1)
        center.result = .failure(.failed(.file, "写不进去"))
        await #expect(throws: ActionError.failed(.file, "写不进去")) { try await context.perform("old.go") }
    }

    @Test func 新参数通知一次_取一次即清() {
        let center = Center([Old.manifest]), context = SettingsBench(center).context!
        var sent = 0
        let token = context.changes.observe { sent += 1 }
        #expect(context.takeArgument() == nil)
        context.deliver("目录")
        #expect(sent == 1 && context.takeArgument() == "目录" && context.takeArgument() == nil)
        context.deliver("甲"); context.deliver("乙")
        #expect(sent == 3 && context.takeArgument() == "乙")
        center.changes.send()
        #expect(sent == 4)
        token.cancel()
    }

    @Test func 开关与实例如实转告_不创建() throws {
        let center = Center([Old.manifest]), context = SettingsBench(center).context!
        #expect(context.isEnabled && context.liveInstance() == nil && context.folder(.cache) != nil && context.folder(.content) == nil)
        center.off = ["old"]
        center.live = try Old(context: ComponentContext(owner: Ledger().host) { _ in nil })
        #expect(!context.isEnabled && context.liveInstance() === center.live)
    }

    @Test func 关闭只算一次_之后不再转发() {
        let bench = SettingsBench(Center([Old.manifest])), context = bench.context!
        var sent = 0
        let token = context.changes.observe { sent += 1 }
        context.close(); context.close()
        bench.center.changes.send()
        #expect(bench.closed == 1 && sent == 0)
        token.cancel()
    }
}
