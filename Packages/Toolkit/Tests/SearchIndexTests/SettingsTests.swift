import Contracts
import Foundation
import SearchCommon
@testable import SearchIndex
import SwiftUI
import Testing
import ToolkitTestSupport

/// 只记下设置页发起了什么。
@MainActor private final class Center: CommandCenter {
    let catalog: Catalog, changes = ChangeSignal(), sessions: [Session] = []
    var started: [Invocation] = [], onStart: (Invocation) -> Void = { _ in }
    init(_ catalog: Catalog) { self.catalog = catalog }
    func availability(of action: ActionID, kind: Content.Kind?, from entry: EntryID) -> ActionError? { nil }
    func actions(for kind: Content.Kind, target: ScreenTarget?, from entry: EntryID) -> [ActionDescriptor] { [] }
    func start(_ call: Invocation) throws(ActionError) -> Task<Result<Content, ActionError>, Never> { started.append(call); onStart(call); return Task { .success(.empty) } }
    func control(_ control: SessionControl, session: InvocationID) {}
    func cancel(_ session: InvocationID) {}
}
@MainActor private final class FixedIndex: FileIndex {
    let changes = ChangeSignal()
    var roots: [RootStatus] = [] { didSet { changes.send() } }
    func apply(_ settings: FilesSettings) {}
    func query(_ query: FileQuery, limit: Int) async throws(ActionError) -> IndexAnswer { IndexAnswer() }
    func isCurrent(_ hit: FileHit) -> Bool { true }
    let skipped: [CacheRule.Group: Int] = [:]
    func querySkipped(_ query: FileQuery, limit: Int) async throws(ActionError) -> [FileHit] { [] }
    func skips(_ paths: [String]) async throws(ActionError) -> [String: CacheRule.ID] { [:] }
    func locate(_ folder: URL) async -> RootRecord? { nil }
    func refresh(_ root: UUID) {}
    func rebuild(_ root: UUID) {}
    func clear() async {}
    func searchEnded() {}
    func shutdown() async {}
}

/// 现成的位置照测试给的答，不碰本机的磁盘。`hold` 过的那一问停住，`release` 才答。
final class FakePlaces: PlacesDisk, @unchecked Sendable {
    var hasCloud = false, drives: [String]?, disks: [String] = []
    private(set) var asked: [String] = []
    private let lock = NSLock(), gate = DispatchSemaphore(value: 0)
    private var held: Set<String> = []
    func hold(_ question: String) { held.insert(question) }
    func release() { gate.signal() }
    private func note(_ question: String) {
        lock.withLock { asked.append(question) }
        if held.contains(question) { gate.wait() }
    }
    func leadsToFolder(_ path: String) -> Bool { note("cloud"); return hasCloud && path == FolderNames.cloud }
    func names(in folder: String) -> [String]? { note("drives"); return folder == ReadyPlaces.cloudStorage ? drives : nil }
    func volumes() -> [String] { note("volumes"); return disks }
}

/// 认目录照测试盘来认；`slow` 里的路径停住，`release` 才答，`broken` 里的认不出。
final class SlowVolumes: Volumes, @unchecked Sendable {
    let world: World
    var slow: Set<String> = [], broken: Set<String> = []
    private let gate = DispatchSemaphore(value: 0)
    init(_ world: World) { self.world = world }
    func release() { gate.signal() }
    func find(_ key: String) -> Volume? { world.find(key) }
    func locate(_ path: String) -> (volume: Volume, relative: String)? {
        if slow.contains(path) { gate.wait() }
        return broken.contains(path) ? nil : world.locate(path)
    }
    @MainActor func observe(_ body: @escaping @MainActor () -> Void) -> Subscription { world.observe(body) }
}

/// 设置页的「目录」一组。界面用不显示的窗口排版。
@MainActor @Suite struct 目录设置区 {
    private let bench = IndexBench(), center: Center, context: SettingsContext, model: FoldersModel
    private var world: World { bench.world }
    private let places = FakePlaces(), disks: SlowVolumes
    private var fakes: HostFakes { bench.bench.fakes }
    private let calendar = Calendar(identifier: .gregorian)

    init() {
        let runtime = bench.bench.runtime, ledger = bench.bench.ledger, fakes = bench.bench.fakes
        center = Center(bench.bench.router.catalog)
        let (owner, end) = ledger.hostLease()
        context = SettingsContext(component: "search.files", preferences: fakes.vault.preferences("search.files", version: 1), prompts: fakes.prompts.service(for: owner), reveal: fakes.reveal.service(for: owner),
                                  permissions: fakes.permissions.service(for: owner, component: "search.files"), shortcuts: fakes.shortcuts.service(for: owner, component: "search.files"),
                                  center: center, host: runtime, folder: { fakes.folders.existing($0, of: "search.files") }, services: bench.bench.capabilities.context(for: owner, manifest: Holder.manifest), onClose: end)
        disks = SlowVolumes(bench.world)
        model = FoldersModel(context: context, volumes: disks, disk: places)
        world.make("/资料/工作/合同/甲.txt"); world.make("/资料/设计/图.png")
    }
    private var saved: FilesSettings { .load(context.preferences) }
    /// 等手上的那件事做完。
    private func done() async { await model.work?.value; await Task.yield() }
    private func add(_ path: String) async { model.add(); fakes.files.onPick = { _ in URL(filePath: path) }; model.choose(); await done(); model.commit(); await done() }

    @Test func 工具只改命中的目录且不覆盖较新的偏好() async throws {
        await add("/资料/工作")
        await add("/资料/设计")
        let roots = saved.roots
        try FilesSettings.edit(context.preferences) { $0.searchesContent = true }
        let pause = FolderCommand(.pause, path: "/资料/工作")
        let result = await pause.apply(to: context)
        #expect(result.changed == true && result.id == roots.first?.id)
        #expect(saved.searchesContent && saved.roots.map(\.isPaused) == [true, false])
        let again = await pause.apply(to: context)
        #expect(again.changed == false)
        let wrong = await FolderCommand(.remove, path: "/资料", confirm: true).apply(to: context)
        let missing = await FolderCommand(.remove, path: "/资料/工作").apply(to: context)
        #expect(wrong.error == "root_not_found" && missing.error == "confirmation_required")
        #expect(saved.roots.map(\.id) == roots.map(\.id))
        let removed = await FolderCommand(.remove, path: "/资料/工作", confirm: true).apply(to: context)
        #expect(removed.changed == true && saved.roots == Array(roots.suffix(1)))
    }

    @Test func 工具添加和改指目录每次都要用户允许() async throws {
        let base = URL.temporaryDirectory.appending(path: UUID().uuidString), one = base.appending(path: "甲\n乙"), two = base.appending(path: "丙")
        defer { try? FileManager.default.removeItem(at: base) }
        for folder in [one, two] { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        let add = FolderCommand(.add, path: one.path)
        let refused = await add.apply(to: context)
        #expect(refused.error == "user_declined" && saved.roots.isEmpty && center.started.isEmpty)
        // 换行不照原样显示，「允许」不接回车。
        let question = try #require(fakes.prompts.asked.first)
        #expect(question.detail?.contains("甲\u{FFFD}乙") == true && !question.buttons.contains { $0.role == .primary })

        fakes.prompts.answer = { _ in Answer(button: "ok") }
        let added = await add.apply(to: context), root = try #require(saved.roots.first)
        #expect(added.changed == true && fakes.prompts.asked.count == 2)
        let again = await add.apply(to: context)
        #expect(again.changed == false && fakes.prompts.asked.count == 2)   // 已经有了，不问

        let relink = FolderCommand(.relink, path: root.path, newPath: two.path, confirm: true)
        fakes.prompts.answer = { _ in nil }
        let kept = await relink.apply(to: context)
        #expect(kept.error == "user_declined" && saved.roots == [root])
        fakes.prompts.answer = { _ in Answer(button: "ok") }
        let moved = await relink.apply(to: context)
        #expect(moved.changed == true && saved.roots.map(\.id) == [root.id] && saved.roots[0].path.hasSuffix("/丙"))
        #expect(fakes.prompts.asked.last?.detail?.contains("/丙") == true)
    }

    @Test func 工具撤销排除要允许_等的时候改了别的设置不丢() async throws {
        await add("/资料/工作")
        try FilesSettings.edit(context.preferences) { $0.excludes.append(.path("/资料/工作/合同")) }
        let undo = FolderCommand(.unexclude, path: "/资料/工作/合同")
        let refused = await undo.apply(to: context)
        #expect(refused.error == "user_declined" && saved.excludedFolders == ["/资料/工作/合同"])
        fakes.prompts.answer = { [context] _ in
            try? FilesSettings.edit(context.preferences) { $0.searchesContent = true }
            return Answer(button: "ok")
        }
        let done = await undo.apply(to: context)
        #expect(done.changed == true && saved.excludedFolders.isEmpty && saved.searchesContent)
        let asked = fakes.prompts.asked.count, again = await undo.apply(to: context)
        #expect(again.changed == false && fakes.prompts.asked.count == asked)
    }

    @Test func 问的时候目录换了地方_答应了也不做() async throws {
        let base = URL.temporaryDirectory.appending(path: UUID().uuidString), link = base.appending(path: "入口"), files = FileManager.default
        defer { try? files.removeItem(at: base) }
        for name in ["甲", "乙"] { try files.createDirectory(at: base.appending(path: name), withIntermediateDirectories: true) }
        try files.createSymbolicLink(at: link, withDestinationURL: base.appending(path: "甲"))
        fakes.prompts.answer = { _ in
            try? FileManager.default.removeItem(at: link)
            try? FileManager.default.createSymbolicLink(at: link, withDestinationURL: base.appending(path: "乙"))
            return Answer(button: "ok")
        }
        let reply = await FolderCommand(.add, path: link.path).apply(to: context)
        #expect(reply.error == "changed_while_asking" && saved.roots.isEmpty)
    }

    @Test func 没人回答就收起不改_过期的请求不再问() async throws {
        await add("/资料/工作")
        try FilesSettings.edit(context.preferences) { $0.excludes.append(.path("/资料/工作/合同")) }
        let key = bench.folder.appending(path: "port")
        try UUID().uuidString.write(to: key, atomically: true, encoding: .utf8)
        let service = FolderControl.listen(key: key) { [context] in context }
        let listening = try #require(service)
        defer { listening.cancel() }
        fakes.prompts.answer = { _ in Answer(button: "ok") }
        let late = try await FolderCommand(.unexclude, path: "/资料/工作/合同", within: -1).send(key: key)
        #expect(late?.error == "expired" && fakes.prompts.asked.isEmpty)
        fakes.prompts.window = Gate()
        let silent = try await FolderCommand(.unexclude, path: "/资料/工作/合同", within: 1).send(key: key)
        #expect(silent?.error == "approval_timeout" && saved.excludedFolders == ["/资料/工作/合同"])
    }

    @Test func 工具经本机端口发请求并等应用回执() async throws {
        await add("/资料/工作")
        let key = bench.folder.appending(path: "port")
        try UUID().uuidString.write(to: key, atomically: true, encoding: .utf8)
        let service = FolderControl.listen(key: key) { [context] in context }
        let listening = try #require(service)
        defer { listening.cancel() }
        let reply = try await FolderCommand(.pause, path: "/资料/工作").send(key: key)
        #expect(reply?.changed == true && saved.roots.first?.isPaused == true)
    }

    @Test func 点添加并扫描才写下_取消不留_同一个目录不重复加() async {
        model.start()
        model.add()
        model.draft?.excludes = [.name("旧")]
        model.commit()   // 还没选目录
        #expect(saved.roots.isEmpty && model.draft != nil)
        model.draft = nil
        #expect(saved.excludes == ExcludeRule.defaults)
        await add("/资料/工作")
        #expect(saved.roots.map(\.title) == ["工作"] && saved.roots[0].relative == "资料/工作" && saved.roots[0].volume == "主盘" && model.draft == nil)
        #expect(center.started.map(\.action) == ["search.files.sync"] && center.started[0].source == .settings)
        model.add(); model.draft?.excludes = [.name("旧")]
        model.choose(); await done(); model.commit(); await done()
        #expect(saved.roots.count == 1 && saved.excludes == [.name("旧")])
        world.addDisk("归档", at: "/Volumes/归档盘")
        await add("/Volumes/归档盘")
        #expect(saved.roots.last?.relative == "" && model.rows.last?.symbol == "externaldrive")
        fakes.files.onPick = { _ in nil }
        model.add(); model.choose(); await done()
        #expect(model.draft?.folder == nil && fakes.prompts.asked.isEmpty)
    }
    @Test func 从搜索面板跳过来直接弹添加() {
        context.deliver(FilesReveal.add)
        model.start()
        #expect(model.draft != nil)
        model.draft = nil
        context.changes.send()   // 只弹一次
        #expect(model.draft == nil)
        context.deliver(FilesReveal.add)
        #expect(model.draft != nil)
    }
    @Test func 内置规则全关了就不说会自动略过() throws {
        #expect(model.skipsCaches)
        var settings = saved
        settings.offCacheGroups = [.web]; try context.preferences.save(settings)
        #expect(FoldersModel(context: context, volumes: world, disk: places).skipsCaches)
        settings.offCacheGroups = Set(CacheRule.Group.allCases); try context.preferences.save(settings)
        #expect(!FoldersModel(context: context, volumes: world, disk: places).skipsCaches)
    }
    @Test func 移除与重建先问_说清数量与留下的() async {
        model.start()
        await add("/资料/工作"); await add("/资料/工作/合同")
        var row = model.rows[0]
        row.count = 36_900
        model.rebuild(row); await done()
        model.remove(row); await done()
        #expect(fakes.prompts.asked.map(\.title) == ["重建「工作」的索引？", "移除「工作」？"])
        #expect(fakes.prompts.asked.map(\.detail) == ["重新扫描 36,900 项，期间结果可能不全。", "删除它的索引，文件不受影响。「合同」单独添加过，继续保留。"])
        #expect(fakes.prompts.asked.flatMap(\.buttons).map(\.title) == ["取消", "重建", "取消", "移除"] && saved.roots.count == 2)
        center.started = []
        fakes.prompts.answer = { _ in Answer(button: "ok") }
        model.rebuild(row); await done(); await done()
        #expect(center.started.map(\.action) == ["search.files.rebuild"] && center.started[0].input == .text(row.id.uuidString))
        model.remove(row); await done(); await done()
        #expect(saved.roots.map(\.title) == ["合同"] && model.rows.map(\.title) == ["合同"] && center.started.last?.action == "search.files.sync")
        model.remove(model.rows[0]); await done()
        #expect(fakes.prompts.asked.last?.detail == "删除它的索引，文件不受影响。")
        // 新版本写的库：不知道有多少项，而且会全部重来。
        fakes.prompts.answer = { _ in Answer(button: "cancel") }
        row.display = .newer; row.count = 0
        model.rebuild(row); await done()
        #expect(fakes.prompts.asked.last?.detail == "重新扫描这个目录，期间结果可能不全。")
        await add("/资料/设计"); await add("/资料/工作")
        model.rebuild(row); await done()
        #expect(fakes.prompts.asked.last?.detail == "重新扫描 2 个目录，期间结果可能不全。")
    }
    @Test func 打开页面时有看不到的目录就再看一次_改过大小写的不重复加() async throws {
        world.make("/资料/work/甲.txt")
        let id = bench.add("/资料/work"), index = FixedIndex()
        try context.preferences.save(bench.settings)
        bench.bench.capabilities.register(.fileIndex) { _ in index }
        _ = try bench.bench.runtime.activate("search.files")
        for (display, count) in [(RootStatus.Display.current, 0), (.offline, 1), (.missing, 2), (.denied, 3), (.unreadable, 4)] {
            index.roots = [RootStatus(id: id, title: "work", path: "/资料/work", display: display)]
            model.start(); await done(); model.stop()
            #expect(center.started.count == count && center.started.allSatisfy { $0.action == "search.files.sync" })
        }
        world.move("/资料/work", to: "/资料/Work")
        index.roots = [RootStatus(id: id, title: "work", path: "/资料/Work", display: .current)]
        model.start()
        await add("/资料/Work")
        #expect(saved.roots.count == 1)
    }
    /// 去系统设置允许再切回来，页面没有消失过。通知是直接发的，不动前台。
    @Test func 页面开着时从别的应用回来_有读不了的再看一次_没有就不看() async throws {
        let id = bench.add("/资料/工作"), index = FixedIndex()
        try context.preferences.save(bench.settings)
        bench.bench.capabilities.register(.fileIndex) { _ in index }
        _ = try bench.bench.runtime.activate("search.files")
        func show(_ display: RootStatus.Display) { index.roots = [RootStatus(id: id, title: "工作", path: "/资料/工作", display: display)] }
        func comeBack() async { NotificationCenter.default.post(name: NSApplication.didBecomeActiveNotification, object: nil); await done() }
        show(.current)
        let page = Offscreen.host(FoldersSection(model), width: 588)
        #expect(await eventually { model.isLive })
        await comeBack()
        #expect(center.started.isEmpty)
        for (display, count) in [(RootStatus.Display.unreadable, 1), (.denied, 2), (.current, 2)] {
            show(display); await comeBack()
            #expect(center.started.count == count && center.started.allSatisfy { $0.action == "search.files.sync" }, "\(display)")
        }
        show(.unreadable); model.stop(); await comeBack()   // 页面看不见就不看
        #expect(center.started.count == 2)
        withExtendedLifetime(page) {}
    }
    @Test func 暂停只动那一个_重新选择留着编号_访达里显示() async {
        model.start()
        await add("/资料/工作"); await add("/资料/设计")
        let id = saved.roots[0].id
        model.setPaused(id, true)
        #expect(saved.roots.map(\.isPaused) == [true, false] && model.rows[0].display == .paused)
        world.make("/资料/新工作/乙.txt")
        fakes.files.onPick = { _ in URL(filePath: "/资料/新工作") }
        model.relink(id); await done()
        #expect(saved.roots[0].id == id && saved.roots[0].title == "新工作" && saved.roots[0].relative == "资料/新工作" && saved.roots.count == 2)
        model.reveal(model.rows[1])
        #expect(fakes.files.revealed.last?.map(\.path) == ["/资料/设计"])
        fakes.files.onPick = { _ in URL(filePath: "/资料/设计") }   // 选到已经有的那个，并成一条
        model.relink(id); await done()
        #expect(saved.roots.map(\.title) == ["设计"])
    }
    @Test func 组件没在运行时读一眼库里的数量_不建实例_运行着就跟着它变() async throws {
        let id = bench.add("/资料/工作")
        #expect(try await bench.matches("/资料/工作"))
        await bench.index.shutdown()
        try context.preferences.save(bench.settings)
        model.start()
        #expect(model.rows.first?.count == 2 && model.rows.first?.bytes ?? 0 > 0 && model.rows.first?.checkedAt != nil && !model.isLive)
        #expect(bench.bench.instance(Holder.self) == nil)
        let index = FixedIndex()
        index.roots = [RootStatus(id: id, title: "工作", path: "/资料/工作", display: .scanning, count: 5)]
        bench.bench.capabilities.register(.fileIndex) { _ in index }
        _ = try bench.bench.runtime.activate("search.files")
        center.changes.send()
        #expect(model.isLive && model.rows.first?.display == .scanning)
        index.roots[0].count = 9
        #expect(model.rows.first?.count == 9)
        model.stop()
        index.roots[0].count = 10
        #expect(model.rows.first?.count == 9)   // 页面看不见就不跟
    }

    private func row(_ display: RootStatus.Display, _ change: (inout RootStatus) -> Void = { _ in }) -> RootStatus {
        var row = RootStatus(id: UUID(), title: "工作目录", path: "/资料/工作", display: display, count: 21_400, bytes: 400_000)
        change(&row)
        return row
    }
    @Test func 各种状态的文字与按钮照画板() {
        let states: [(RootStatus, String, [String])] = [
            (row(.scanning), "21,400 项", ["暂停扫描", "更多"]),
            (row(.rebuilding) { $0.total = 36_900 }, "21,400 / 36,900 项", ["暂停重建", "更多"]),
            (row(.current) { $0.count = 1286; $0.checkedAt = .now }, "1,286 项，0.4 MB", ["更多"]),
            (row(.paused), "21,400 项，可能过期", ["继续", "更多"]),
            (row(.deferred(.recording)), "21,400 项", ["更多"]),
            (row(.denied), "结果已隐藏", ["重新选择…"]), (row(.missing), "结果已隐藏", ["重新选择…"]),
            (row(.offline), "21,400 项", ["更多"]), (row(.unreadable), "21,400 项", ["重试", "更多"]), (row(.checking), "21,400 项", ["更多"]),
            (row(.full), "21,400 项", ["重试"]), (row(.failed), "21,400 项", ["重试"]), (row(.failed) { $0.count = 0 }, "", ["重试"]), (row(.newer) { $0.count = 0 }, "", ["重建…"]),
        ]
        for (row, detail, buttons) in states {
            #expect(FolderText.detail(row) == detail)
            let page = Offscreen.host(FolderRow(row: row, model: model), width: 588)
            #expect(page.size.height == 50, "\(row.display)")
            let names = page.elements.filter { [.button, .popUpButton, .menuButton].contains($0.role) }.map { $0.role == .menuButton ? "更多" : $0.label ?? "" }
            #expect(names == buttons, "\(row.display)")
        }
        let now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 24, hour: 15))!
        // 地区与小时制写明，不跟跑测试的这台机器。
        func time(_ month: Int, _ day: Int, _ hour: Int, year: Int = 2026, in locale: String = "zh_CN") -> String {
            FolderText.time(calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: 5))!, now: now, calendar: calendar, locale: Locale(identifier: locale))
        }
        #expect([time(12, 24, 9), time(12, 23, 21), time(12, 20, 1), time(3, 1, 8, year: 2025)] == ["今天 9:05", "昨天 21:05", "12月20日", "2025年3月1日"])
        #expect([time(12, 24, 9, in: "zh-Hans_US"), time(12, 23, 21, in: "zh-Hans_US")] == ["今天 上午9:05", "昨天 晚上9:05"])
    }
    /// 英文最窄 362：放不下时状态挪到名称下面，仍放得下的不变高；不许挪时（中文）一向 50。
    @Test func 放不下时状态挪到第二行_按钮不出界() throws {
        let long = row(.unreadable) { $0.unreadable = .init(count: 1, folders: [.init(path: "/资料/" + String(repeating: "很长的名称", count: 4), reason: .failed)]) }
        for (row, isTall) in [(long, true), (row(.current), false)] {
            func page(_ canStack: Bool) -> Offscreen { Offscreen.host(FolderRow(row: row, model: model, canStack: canStack).frame(width: 362)) }
            #expect(page(false).size.height == 50 && (page(true).size.height > 50) == isTall, "\(row.display) \(page(true).size)")
            #expect(page(true).elements.filter { [.button, .menuButton].contains($0.role) }.allSatisfy { $0.frame.maxX <= 348 })
            #expect(!isTall || page(true).labels.contains(FolderText.unreadable(row.unreadable)))
        }
        #expect(Offscreen.host(FolderRow(row: row(.full), model: model, canStack: true), width: 588).size.height == 50)
    }
    @Test func 写出哪个文件夹读不了_按钮随原因变() async throws {
        let home = URL.homeDirectory.path
        func row(_ count: Int, _ folders: (String, RootStatus.Unreadable.Reason)...) -> RootStatus {
            self.row(.unreadable) { $0.unreadable = .init(count: count, folders: folders.map { .init(path: $0.0, reason: $0.1) }) }
        }
        let states: [(RootStatus, String, String, String)] = [
            (row(1, (home + "/Desktop", .unauthorized)), "「桌面」读不了", "去允许", "个人 / 桌面：系统没允许"),
            (row(2, (home + "/Desktop", .unauthorized), (home + "/Documents", .unauthorized)), "2 个文件夹读不了", "去允许", "个人 / 桌面：系统没允许\n个人 / 文稿：系统没允许"),
            (row(1, ("/资料/工作/合同", .forbidden)), "「合同」读不了", "在访达中显示", "资料 / 工作 / 合同：没有权限"),
            (row(1, ("/资料/工作/合同", .failed)), "「合同」读不了", "重试", "资料 / 工作 / 合同：磁盘出错"),
            (row(1200, ("/资料/工作/合同", .forbidden), (home + "/Desktop", .unauthorized)), "1,200 个文件夹读不了", "重试", "资料 / 工作 / 合同：没有权限\n个人 / 桌面：系统没允许"),
        ]
        for (row, text, button, places) in states {
            #expect(FolderText.unreadable(row.unreadable) == text && FolderText.places(row.unreadable) == places && FolderText.hover(row.unreadable) == text + "\n" + places)
            let page = Offscreen.host(FolderRow(row: row, model: model), width: 588)
            #expect(page.size.height == 50 && page.labels.contains(text))
            #expect(page.elements.filter { [.button, .popUpButton, .menuButton].contains($0.role) }.map { $0.role == .menuButton ? "更多" : $0.label ?? "" } == [button, "更多"])
        }
        #expect(FolderText.hover(nil) == "有文件夹读不了" && FolderText.hover(.init(count: 2, folders: [])) == "有文件夹读不了")
        // 名称再长，按钮也不被挤出去。
        let long = Offscreen.host(FolderRow(row: row(1, ("/资料/" + String(repeating: "很长的名称", count: 20), .forbidden)), model: model), width: 588)
        #expect(try #require(long.labeled("在访达中显示")).frame.maxX < 560 && long.size == CGSize(width: 588, height: 50))
        Offscreen.host(FolderRow(row: states[2].0, model: model), width: 588).labeled("在访达中显示")?.press()
        #expect(await eventually { fakes.files.revealed.last?.map(\.path) == ["/资料/工作/合同"] })
    }
    @Test func 去允许打开文件与文件夹_打不开就退到隐私与安全性() {
        let page = "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension"
        for (opens, expected) in [(true, [page + "?Privacy_FilesAndFolders"]), (false, [page + "?Privacy_FilesAndFolders", page])] {
            var asked: [String] = []
            let model = FoldersModel(context: context, volumes: world, disk: places) { asked.append($0.absoluteString); return opens }
            Offscreen.host(FolderRow(row: row(.unreadable) { $0.unreadable = .init(count: 1, folders: [.init(path: "/资料/工作/合同", reason: .unauthorized)]) }, model: model), width: 588).labeled("去允许")?.press()
            #expect(asked == expected)
        }
    }
    /// 提示窗只有标题，没有说明；英文每个实词大写。
    @Test func 选的目录读不了_英文写成标题() async {
        await #expect(processExitsWith: .success) {
            setenv("POPDO_LANGUAGE", "en", 1)
            await Task { @MainActor in
                let page = 目录设置区()
                page.model.start(); page.model.add()
                page.world.mount("主盘", false)                                // 选好以后盘断开了，认不出它在哪
                page.fakes.files.onPick = { _ in URL(filePath: "/资料/工作") }
                page.model.choose(); await page.done(); await page.done()      // 选完一件，提示另起一件
                #expect(page.fakes.prompts.asked.map(\.title) == ["This Folder Can’t Be Read"] && page.model.draft?.folder == nil)
            }.value
        }
    }
    @Test func 换主题跟得上() async {
        model.start()
        await add("/资料/工作"); await add("/资料/设计")
        #expect(await themeFaults("目录") { Offscreen.host(FoldersSection(model), width: 588).window } == [])
        model.add()
        #expect(await themeFaults("添加目录", onPage: true) { Offscreen.host(AddFolderSheet(model: model)).window } == [])
        #expect(await fieldFaults(in: Offscreen.host(AddFolderSheet(model: model)).window) == [])
        model.draft = nil
    }
    @Test func 一组与添加面板的尺寸照画板() async {
        model.start()
        await add("/资料/工作"); await add("/资料/设计")
        let page = Offscreen.host(FoldersSection(model), width: 588)
        #expect(abs(page.size.height - 129) < 0.5)
        #expect(page.elements.contains { $0.label == "添加目录" && $0.role == .button })
        model.add()
        let sheet = Offscreen.host(AddFolderSheet(model: model))
        #expect(sheet.size.width == 460 && abs(sheet.size.height - 338) <= 6, "\(sheet.size)")
        #expect(sheet.elements.contains { ($0.value as? String ?? $0.label)?.hasSuffix("不记正文。\n开发缓存会自动略过。") == true })
        #expect(sheet.elements.first { $0.label == "添加并扫描" }?.isEnabled == false)
        fakes.files.onPick = { _ in URL(filePath: "/资料/工作") }
        let button = popUp(sheet)
        #expect(button?.titleOfSelectedItem == "选择…")
        pick(button, "其他…")
        await done()
        #expect(model.draft?.folder?.path == "/资料/工作")
        #expect(await eventually { sheet.elements.first { $0.label == "添加并扫描" }?.isEnabled == true })
    }

    // MARK: 现成的位置

    private let home = URL.homeDirectory.path
    private var drive: String { ReadyPlaces.cloudStorage + "/OneDrive-Personal" }
    private func popUp(_ sheet: Offscreen) -> NSPopUpButton? {
        func find(_ view: NSView) -> NSPopUpButton? { view as? NSPopUpButton ?? view.subviews.lazy.compactMap(find).first }
        return find(sheet.view)
    }
    /// 菜单里看得见的几项，分隔线写成「—」。
    private func titles(_ button: NSPopUpButton?) -> [String] { button?.itemArray.filter { !$0.isHidden }.map { $0.isSeparatorItem ? "—" : $0.title } ?? [] }
    private func pick(_ button: NSPopUpButton?, _ title: String) {
        guard let button, let item = button.itemArray.first(where: { !$0.isHidden && $0.title == title }) else { Issue.record("菜单里没有 \(title)"); return }
        button.select(item)
        button.sendAction(button.action, to: button.target)
    }
    private func makePlaces() {
        world.make(home + "/甲.txt"); world.make(FolderNames.cloud + "/乙.txt"); world.make(drive + "/丙.txt")
        world.make(ReadyPlaces.cloudStorage + "/Dropbox/丁.txt")
        world.addDisk("归档", at: "/Volumes/归档盘")
        places.hasCloud = true; places.drives = ["OneDrive-Personal", ".隐藏", "Dropbox"]; places.disks = ["/Volumes/归档盘"]
    }

    @Test func 菜单里现成的位置与次序照卡上_打开面板才问() async {
        makePlaces()
        model.start()
        #expect(places.asked.isEmpty)
        model.add()
        #expect(await eventually { model.choices.count == 5 })
        #expect(model.choices == [home, FolderNames.cloud, ReadyPlaces.cloudStorage + "/Dropbox", drive, "/Volumes/归档盘"])
        let sheet = Offscreen.host(AddFolderSheet(model: model))
        #expect(titles(popUp(sheet)) == ["整个个人文件夹", "iCloud 云盘", "Dropbox", "OneDrive-Personal", "归档盘", "—", "其他…"])
        #expect(sheet.size.width == 460 && abs(sheet.size.height - 338) <= 6, "\(sheet.size)")
    }
    @Test func 从菜单选了再取消什么都不留_添加并扫描才写下() async {
        makePlaces()
        model.start(); model.add()
        #expect(await eventually { model.choices.count == 5 })
        let sheet = Offscreen.host(AddFolderSheet(model: model))
        pick(popUp(sheet), "OneDrive-Personal"); await done()
        #expect(model.draft?.folder?.path == drive && model.draft?.place == drive)
        #expect(await eventually { popUp(sheet)?.titleOfSelectedItem == "OneDrive-Personal" })
        #expect(await eventually { sheet.elements.first { $0.label == "添加并扫描" }?.isEnabled == true })
        model.draft = nil
        #expect(saved.roots.isEmpty && center.started.isEmpty)
        model.add()
        #expect(model.draft?.folder == nil)
        model.choose(drive); await done(); model.commit(); await done()
        #expect(saved.roots.map(\.title) == ["OneDrive-Personal"] && saved.roots[0].path == drive)
    }
    @Test func 存下的名称与卡上一样_个人文件夹不写用户名_盘照盘名() async {
        makePlaces()
        model.start()
        for place in [home, FolderNames.cloud, "/Volumes/归档盘"] {
            model.add(); model.choose(place); await done(); model.commit(); await done()
        }
        // 盘不在个人文件夹里，名称照认目录时读到的盘名（测试里的盘没有盘名，退到挂载处），与卡上走的是同一处。
        let disk = await RootRecord.locate("/Volumes/归档盘", world)
        #expect(saved.roots.map(\.title) == ["个人", "iCloud 云盘", disk?.title ?? ""] && saved.roots[0].title != (home as NSString).lastPathComponent)
    }
    @Test func 加过的不列_一项都没有时点了直接开窗口() async {
        makePlaces()
        model.start()
        await add(home); await add(drive)
        model.add()
        #expect(await eventually { model.choices.count == 3 })
        #expect(model.choices == [FolderNames.cloud, ReadyPlaces.cloudStorage + "/Dropbox", "/Volumes/归档盘"])
        model.draft = nil
        for place in model.choices + [FolderNames.cloud, ReadyPlaces.cloudStorage + "/Dropbox", "/Volumes/归档盘"] { await add(place) }
        model.add()
        #expect(await eventually { places.asked.count >= 6 })
        #expect(model.choices.isEmpty)
        let sheet = Offscreen.host(AddFolderSheet(model: model))
        #expect(popUp(sheet) == nil)
        fakes.files.onPick = { _ in URL(filePath: "/资料/工作") }
        sheet.elements.first { $0.label == "目录" && $0.role == .button }?.press()
        await done()
        #expect(model.draft?.folder?.path == "/资料/工作")
    }
    @Test func 不答复的那一处不挡别的_答了再补_不另开一问() async {
        makePlaces()
        places.hold("drives")
        model.start(); model.add()
        #expect(await eventually { model.choices == [home, FolderNames.cloud, "/Volumes/归档盘"] })
        let sheet = Offscreen.host(AddFolderSheet(model: model))
        #expect(titles(popUp(sheet)).suffix(2) == ["—", "其他…"])
        fakes.files.onPick = { _ in URL(filePath: "/资料/工作") }
        pick(popUp(sheet), "其他…"); await done()
        #expect(model.draft?.folder?.path == "/资料/工作" && model.draft?.place == nil)
        model.draft = nil; model.add()
        #expect(await eventually { model.choices.count == 3 })
        #expect(places.asked.filter { $0 == "drives" }.count == 1)
        places.release()
        #expect(await eventually { model.choices.count == 5 })
    }
    @Test func 只认最后一次选的_慢的晚到不盖掉_等着时不能添加() async {
        makePlaces(); disks.slow = [drive]
        model.start(); model.add()
        #expect(await eventually { model.choices.count == 5 })
        let sheet = Offscreen.host(AddFolderSheet(model: model))
        func canAdd() -> Bool { sheet.elements.first { $0.label == "添加并扫描" }?.isEnabled == true }
        model.choose(home); await done()
        // 等着的时候显示的是后选的这个，写不下先前那个。
        model.choose(drive)
        let first = model.work
        #expect(model.draft?.place == drive && model.draft?.folder == nil)
        #expect(await eventually { popUp(sheet)?.titleOfSelectedItem == "OneDrive-Personal" && !canAdd() })
        model.commit()
        #expect(saved.roots.isEmpty && model.draft != nil)
        model.choose(FolderNames.cloud); await done()
        disks.release(); await first?.value
        #expect(model.draft?.folder?.path == FolderNames.cloud && model.draft?.place == FolderNames.cloud)
        // 从窗口选的也算后选的。
        model.choose(drive)
        let second = model.work
        fakes.files.onPick = { _ in URL(filePath: "/资料/工作") }
        model.choose(); await done()
        disks.release(); await second?.value
        #expect(model.draft?.folder?.path == "/资料/工作" && model.draft?.place == nil)
        // 窗口选的答得慢、之后从菜单另选：一样丢掉。
        disks.slow = ["/资料/设计"]
        fakes.files.onPick = { _ in URL(filePath: "/资料/设计") }
        model.choose()
        let third = model.work
        #expect(await eventually { model.draft?.folder == nil })
        #expect(!canAdd())
        model.choose(home); await done()
        disks.release(); await third?.value
        #expect(model.draft?.folder?.path == home && model.draft?.place == home)
    }
    @Test func 面板关了以后晚到的丢掉_读不了也不弹() async {
        makePlaces(); disks.slow = [drive]
        for broken in [false, true] {
            disks.broken = broken ? [drive] : []
            model.add()
            model.choose(drive)
            let slow = model.work
            model.draft = nil; model.add()
            disks.release(); await slow?.value; await done()
            #expect(model.draft?.folder == nil && model.draft?.place == nil && fakes.prompts.asked.isEmpty)
            model.choose(drive)
            let closed = model.work
            model.draft = nil
            disks.release(); await closed?.value; await done()
            #expect(model.draft == nil && fakes.prompts.asked.isEmpty)
        }
    }
    @Test func 菜单里选的读不了就说() async {
        model.start(); model.add()
        model.choose("/Volumes/没有的盘"); world.mount("主盘", false)
        await done(); await done()
        #expect(fakes.prompts.asked.map(\.title) == ["这个目录读不了"] && model.draft?.folder == nil && model.draft?.place == nil)
    }

    // MARK: 恢复默认

    private static let restore = "恢复默认…"
    private func agree(then change: @escaping () -> Void = {}) { fakes.prompts.answer = { _ in change(); return Answer(button: "ok") } }
    private func edit(_ change: (inout FilesSettings) -> Void) { _ = try? FilesSettings.edit(context.preferences, change); context.changes.send() }

    @Test func 恢复默认的按钮只在有别的目录时出现_排在加号左边() async throws {
        model.start()
        let page = Offscreen.host(FoldersSection(model), width: 588)
        #expect(!model.isRestorable && page.labeled(Self.restore) == nil)
        await add(home)
        model.setPaused(saved.roots[0].id, true); await done()
        #expect(!model.isRestorable)
        await add("/资料/工作")
        #expect(model.isRestorable)
        #expect(await eventually { page.labeled(Self.restore) != nil })
        let restore = try #require(page.labeled(Self.restore)), plus = try #require(page.labeled("添加目录"))
        #expect(restore.frame.size == plus.frame.size && restore.frame.minY == plus.frame.minY && restore.frame.maxX + 8 == plus.frame.minX)
        // 认位置，不认存下的名称与路径。
        edit { $0.roots.removeLast(); $0.roots[0].title = "随便"; $0.roots[0].path = "/旧写法" }
        #expect(await eventually { !model.isRestorable })
        #expect(await eventually { page.labeled(Self.restore) == nil })
    }
    @Test func 恢复默认先问_取消不改_连点只问一次() async throws {
        model.start()
        await add(home); await add("/资料/工作"); await add("/资料/设计")
        let before = saved, gate = Gate()
        center.started = []; fakes.prompts.window = gate
        model.restore(); model.restore()
        #expect(await eventually { fakes.prompts.asked.count == 1 })
        model.restore()
        gate.open(); await done()
        fakes.prompts.window = nil
        #expect(fakes.prompts.asked.map(\.title) == ["目录恢复默认？"] && fakes.prompts.asked[0].detail == "只留整个个人文件夹。「工作」「设计」的索引会删除，文件不受影响。")
        #expect(fakes.prompts.asked[0].buttons.map(\.title) == ["取消", "恢复默认"])
        #expect(saved == before && center.started.isEmpty)
        for name in ["甲", "乙"] { world.make("/资料/\(name)/a.txt"); await add("/资料/\(name)") }
        model.restore(); await done()
        #expect(fakes.prompts.asked.last?.detail == "只留整个个人文件夹。「工作」「设计」「甲」等 4 个的索引会删除，文件不受影响。")
    }
    @Test func 恢复默认只剩个人文件夹_编号不变_暂停取消_别的偏好不动() async {
        model.start()
        await add("/资料/工作"); await add(home); await add("/资料/设计")
        let id = saved.roots[1].id
        model.setPaused(id, true); await done()
        edit { $0.excludes = [.name("旧")]; $0.offCacheGroups = [.go] }
        center.started = []; agree()
        model.restore(); await done(); await done()
        #expect(saved.roots.map(\.id) == [id] && saved.roots[0].isPaused == false && saved.excludes == [.name("旧")] && saved.offCacheGroups == [.go])
        #expect(center.started.map(\.action) == ["search.files.sync"] && !model.isRestorable && model.rows.map(\.id) == [id])
    }
    @Test func 恢复默认时没加过个人文件夹的加上() async {
        model.start()
        await add("/资料/工作"); agree()
        model.restore(); await done(); await done()
        #expect(fakes.prompts.asked.last?.detail == "改为只查整个个人文件夹，会重新扫描。「工作」的索引会删除，文件不受影响。")
        #expect(saved.roots.map(\.title) == ["个人"] && saved.roots[0].path == home && !saved.roots[0].isPaused)
    }
    @Test func 恢复默认时个人文件夹读不了_存不下_都不改() async {
        model.start()
        await add("/资料/工作"); agree()
        let before = saved
        disks.broken = [home]
        model.restore(); await done(); await done()
        #expect(fakes.prompts.asked.map(\.title) == ["这个目录读不了"] && saved == before && model.isRestorable)
        disks.broken = []
        let memory = MemoryPreferences(try? JSONEncoder().encode(before))
        memory.canSave = false
        let sealed = FoldersModel(context: context.replacing(preferences: memory, prompts: context.prompts, permissions: context.permissions, shortcuts: context.shortcuts), volumes: disks, disk: places)
        center.started = []
        sealed.restore(); await sealed.work?.value; await sealed.work?.value
        #expect(fakes.prompts.asked.map(\.title) == ["这个目录读不了", "目录恢复默认？", "没有保存"])
        #expect(FilesSettings.load(memory) == before && sealed.rows.count == 1 && sealed.isRestorable && center.started.isEmpty)
    }
    @Test func 问的时候别处改了目录_照最新的算_没说过的留着() async {
        model.start()
        await add("/资料/工作"); await add("/资料/设计")
        let moved = saved.roots[1].id
        // 新加一个，换掉一个的位置，再把个人文件夹也加上。
        let own = await RootRecord.locate(home, world)!
        agree { edit { $0.roots.append(RootRecord(title: "合同", path: "/资料/工作/合同", volume: "主盘", relative: "资料/工作/合同")); $0.roots[1].relative = "资料/别处"; $0.roots.append(own) } }
        model.restore(); await done(); await done()
        #expect(saved.roots.map(\.title) == ["设计", "合同", own.title] && saved.roots[0].id == moved && saved.roots[2].id == own.id && model.isRestorable)
    }
    @Test func 认个人文件夹时页面关了_就当没点过_再开还能点() async {
        model.start()
        await add("/资料/工作"); agree()
        disks.slow = [home]
        model.restore()
        let slow = model.work
        model.stop()
        disks.release(); await slow?.value
        #expect(fakes.prompts.asked.isEmpty && saved.roots.map(\.title) == ["工作"])
        disks.slow = []
        model.start(); model.restore(); await done(); await done()
        #expect(fakes.prompts.asked.count == 1 && saved.roots.map(\.title) == ["个人"])
    }
    @Test func 恢复默认的询问_英文() async {
        await #expect(processExitsWith: .success) {
            setenv("POPDO_LANGUAGE", "en", 1)
            await Task { @MainActor in
                let page = 目录设置区()
                page.model.start()
                await page.add("/资料/工作")
                page.model.restore(); await page.done()
                await page.add(page.home)
                page.model.restore(); await page.done()
                for name in ["A", "B", "C"] { page.world.make("/资料/\(name)/a.txt"); await page.add("/资料/\(name)") }
                page.model.restore(); await page.done()
                let asked = page.fakes.prompts.asked
                #expect(Set(asked.map(\.title)) == ["Restore Default Folders?"] && asked[0].buttons.map(\.title) == ["Cancel", "Restore Default"])
                #expect(asked.map(\.detail) == [
                    "Only your entire home folder will be searched, and it will be rescanned. The index will be deleted for “工作”. Your files aren’t affected.",
                    "Only your entire home folder will be kept. The index will be deleted for “工作”. Your files aren’t affected.",
                    "Only your entire home folder will be kept. The index will be deleted for “工作”, “A”, “B”, and others (4 in total). Your files aren’t affected.",
                ])
            }.value
        }
    }
}
