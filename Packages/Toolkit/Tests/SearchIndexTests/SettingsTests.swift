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

/// 设置页的「目录」一组。界面用不显示的窗口排版。
@MainActor @Suite struct 目录设置区 {
    private let bench = IndexBench(), center: Center, context: SettingsContext, model: FoldersModel
    private var world: World { bench.world }
    private var fakes: HostFakes { bench.bench.fakes }
    private let calendar = Calendar(identifier: .gregorian)

    init() {
        let runtime = bench.bench.runtime, ledger = bench.bench.ledger, fakes = bench.bench.fakes
        center = Center(bench.bench.router.catalog)
        let (owner, end) = ledger.hostLease()
        context = SettingsContext(component: "search.files", preferences: fakes.vault.preferences("search.files", version: 1), prompts: fakes.prompts.service(for: owner), reveal: fakes.reveal.service(for: owner),
                                  permissions: fakes.permissions.service(for: owner, component: "search.files"), shortcuts: fakes.shortcuts.service(for: owner, component: "search.files"),
                                  center: center, host: runtime, folder: { fakes.folders.existing($0, of: "search.files") }, services: bench.bench.capabilities.context(for: owner, manifest: Holder.manifest), onClose: end)
        model = FoldersModel(context: context, volumes: bench.world)
        world.make("/资料/工作/合同/甲.txt"); world.make("/资料/设计/图.png")
    }
    private var saved: FilesSettings { .load(context.preferences) }
    /// 等手上的那件事做完。
    private func done() async { await model.work?.value; await Task.yield() }
    private func add(_ path: String) async { model.add(); fakes.files.onPick = { _ in URL(filePath: path) }; model.choose(); await done(); model.commit(); await done() }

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
        #expect(FoldersModel(context: context, volumes: world).skipsCaches)
        settings.offCacheGroups = Set(CacheRule.Group.allCases); try context.preferences.save(settings)
        #expect(!FoldersModel(context: context, volumes: world).skipsCaches)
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
        func time(_ month: Int, _ day: Int, _ hour: Int, year: Int = 2026) -> String {
            FolderText.time(calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: 5))!, now: now, calendar: calendar)
        }
        #expect([time(12, 24, 9), time(12, 23, 21), time(12, 20, 1), time(3, 1, 8, year: 2025)] == ["今天 9:05", "昨天 21:05", "12月20日", "2025年3月1日"])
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
            let model = FoldersModel(context: context, volumes: world) { asked.append($0.absoluteString); return opens }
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
        sheet.elements.first { $0.label == "目录" && $0.role == .button }?.press()
        await done()
        #expect(model.draft?.folder?.path == "/资料/工作")
        #expect(await eventually { sheet.elements.first { $0.label == "添加并扫描" }?.isEnabled == true })
    }
}
