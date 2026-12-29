import Contracts
import Foundation
@testable import PhrasesList
import Testing
import ToolkitTestSupport

/// 真实的运行时加本组件的设置模型，不建窗口。
@MainActor private final class SettingsBench {
    let bench = Bench(plugin: "phrases", PhrasesComponent.self)
    var fakes: HostFakes { bench.fakes }
    /// 不是组件手里的那一个。
    var shelf: PhraseStore!, folder: URL!
    var file: URL { folder.appending(path: "phrases.json") }
    private(set) var context: SettingsContext!
    private(set) var model: PhrasesSettingsModel!

    init(_ phrases: [Phrase] = [], isEnabled: Bool = true) async throws {
        bench.addHostServices()
        folder = try bench.fakes.folders.make(.content, for: "phrases.list")
        shelf = PhraseStore(folder: folder)
        for phrase in phrases { try await shelf.save(phrase) }
        if !isEnabled { try await bench.runtime.disable(["phrases.list"]) }
        context = bench.settingsContext(for: "phrases.list")
        model = PhrasesSettingsModel(context: context)
    }
    func open(_ argument: String? = nil) async {
        if let argument { context.deliver(argument) }
        model.start()
        await model.settled()
    }
    func arrive(_ argument: String) async {
        context.deliver(argument)
        await model.settled()
    }
    var component: PhrasesComponent? { bench.instance(PhrasesComponent.self) }
    func stored() async throws -> [Phrase] { await shelf.forget(); return try await shelf.all() }
    func press(_ button: String) { fakes.prompts.answer = { _ in Answer(button: button) } }
    func lock(_ isLocked: Bool) throws {
        try FileManager.default.setAttributes([.posixPermissions: isLocked ? 0o500 : 0o700], ofItemAtPath: folder.path)
    }
}

@MainActor @Suite struct 短语设置 {
    private let company = Phrase(title: "公司地址", text: "虚构市样例路 88 号\n3 栋 1201", created: Date(timeIntervalSince1970: 1_000_000))
    private let reply = Phrase(text: "您好，已经收到\n稍后回复")

    @Test func 按名称排_起了标题的才带内容() async throws {
        let bench = try await SettingsBench([reply, company])
        await bench.open()
        #expect(bench.model.rows.map(\.name) == ["公司地址", "您好，已经收到"] && bench.model.rows.map(\.preview) == ["虚构市样例路 88 号 3 栋 1201", nil])
        #expect(bench.model.canEdit && bench.component != nil)
    }
    @Test func 一条也没有() async throws {
        let bench = try await SettingsBench()
        await bench.open()
        #expect(bench.model.isLoaded && bench.model.rows.isEmpty && bench.model.problem == nil && bench.model.canEdit)
    }
    @Test func 新建() async throws {
        let bench = try await SettingsBench()
        await bench.open()
        bench.model.openNew()
        let draft = try #require(bench.model.draft)
        #expect(draft.original == nil && !draft.canSave && !draft.isDirty)
        draft.title = "  "; draft.text = "  第一行\n第二行 "
        await bench.model.save()
        let stored = try await bench.stored()
        #expect(bench.model.draft == nil && stored.map(\.text) == ["  第一行\n第二行 "] && stored[0].title == nil)
        #expect(bench.model.rows.map(\.name) == ["第一行"] && bench.model.selection == stored[0].id)
    }
    @Test func 编辑_编号与建立时间不变() async throws {
        let bench = try await SettingsBench([company])
        await bench.open()
        bench.model.edit(company.id)
        let draft = try #require(bench.model.draft)
        #expect(draft.title == "公司地址" && draft.text == company.text && !draft.isDirty && draft.canSave)
        draft.title = "新\n地址"
        #expect(draft.title == "新 地址" && draft.isDirty)
        await bench.model.save()
        let stored = try await bench.stored()
        #expect(stored.map(\.id) == [company.id] && stored[0].title == "新 地址" && stored[0].created == company.created && stored[0].modified > company.created)
    }
    @Test func 空白不能存() async throws {
        let bench = try await SettingsBench()
        await bench.open()
        bench.model.openNew()
        let draft = try #require(bench.model.draft)
        draft.title = "有标题"
        for text in ["", " ", "\n\t \n"] {
            draft.text = text
            #expect(!draft.canSave)
            await bench.model.save()
        }
        #expect(try await bench.stored().isEmpty && bench.model.draft === draft)
    }
    @Test func 超出时写多了几个字_不截断() async throws {
        let bench = try await SettingsBench()
        await bench.open()
        bench.model.openNew()
        let draft = try #require(bench.model.draft)
        draft.text = String(repeating: "字", count: 4000)
        #expect(draft.textExcess == nil && draft.canSave)
        draft.text += "多"
        #expect(draft.textExcess == "超出 1 个字" && !draft.canSave && draft.text.count == 4001)
        draft.text = "短"; draft.title = String(repeating: "题", count: 72)
        #expect(draft.titleExcess == "超出 12 个字" && !draft.canSave && draft.title.count == 72)
        await bench.model.save()
        #expect(try await bench.stored().isEmpty)
    }
    @Test func 改过才问不保存() async throws {
        let bench = try await SettingsBench([company])
        await bench.open()
        bench.model.edit(company.id)
        await bench.model.cancel()
        #expect(bench.model.draft == nil && bench.fakes.prompts.asked.isEmpty)
        bench.model.openNew()
        let draft = try #require(bench.model.draft)
        draft.text = "写到一半"
        bench.press("keep")
        await bench.model.cancel()
        let question = try #require(bench.fakes.prompts.asked.first)
        #expect(bench.model.draft === draft && question.title == "不保存这条短语？" && question.buttons.map(\.title) == ["继续编辑", "不保存"])
        bench.press("discard")
        await bench.model.cancel()
        #expect(bench.model.draft == nil)
        #expect(try await bench.stored().count == 1)
    }
    @Test func 删除前先问() async throws {
        let bench = try await SettingsBench([company, reply])
        await bench.open()
        await bench.model.delete(company.id)   // 按 Esc
        let question = try #require(bench.fakes.prompts.asked.first)
        #expect(question.title == "删除「公司地址」？" && question.detail == "删除后无法找回。" && question.buttons.map(\.title) == ["取消", "删除"])
        #expect(try await bench.stored().count == 2 && bench.model.rows.count == 2)
        bench.press("delete")
        await bench.model.delete(company.id)
        #expect(try await bench.stored().map(\.id) == [reply.id])
        #expect(bench.model.rows.map(\.id) == [reply.id])
    }
    @Test func 没存成时字还在_原文件不变() async throws {
        let bench = try await SettingsBench([company])
        await bench.open()
        bench.model.openNew()
        let draft = try #require(bench.model.draft), before = try Data(contentsOf: bench.file)
        draft.title = "新的"; draft.text = "存不进去"
        try bench.lock(true)
        await bench.model.save()
        try bench.lock(false)
        #expect(bench.model.draft === draft && draft.failure == "没有保存，再试一次" && draft.title == "新的" && draft.text == "存不进去" && !draft.isSaving && draft.canSave)
        #expect(try Data(contentsOf: bench.file) == before)
        await bench.model.save()
        #expect(bench.model.draft == nil && bench.model.rows.count == 2)
    }
    @Test func 满了不能新建_能编辑() async throws {
        let bench = try await SettingsBench()
        let now = "2026-12-28T10:00:00Z"
        let items = (0..<PhraseStore.limit).map { #"{"id":"\#(UUID().uuidString)","text":"第 \#($0) 条","created":"\#(now)","modified":"\#(now)"}"# }
        try Data(#"{"version":1,"phrases":[\#(items.joined(separator: ","))]}"#.utf8).write(to: bench.file)
        await bench.open()
        bench.model.openNew()
        let draft = try #require(bench.model.draft)
        draft.text = "第 501 条"
        #expect(draft.failure == "已有 500 条，先删几条" && !draft.canSave)
        bench.model.draft = nil
        bench.model.edit(bench.model.rows[0].id)
        #expect(bench.model.draft?.canSave == true && bench.model.draft?.failure == nil)
    }

    // MARK: 从别处跳来

    @Test func 参数new与edit() async throws {
        let bench = try await SettingsBench([company])
        await bench.open("new")
        #expect(bench.model.draft != nil && bench.model.draft?.original == nil)
        // 没改过的照换。
        await bench.arrive("edit:\(company.id.uuidString)")
        #expect(bench.model.draft?.original?.id == company.id)
        await bench.arrive("new")
        #expect(bench.model.draft?.original == nil && bench.model.draft != nil)
    }
    @Test func 编号找不到时只打开列表() async throws {
        let bench = try await SettingsBench([company])
        await bench.open("edit:\(UUID().uuidString)")
        #expect(bench.model.draft == nil && bench.model.rows.count == 1)
        for argument in ["edit:", "edit:坏的", "别的"] {
            await bench.arrive(argument)
            #expect(bench.model.draft == nil)
        }
    }
    @Test func 改到一半又跳来_停在原来那张() async throws {
        let bench = try await SettingsBench([company])
        await bench.open("new")
        let draft = try #require(bench.model.draft)
        draft.text = "写到一半"
        await bench.arrive("edit:\(company.id.uuidString)")
        await bench.arrive("new")
        #expect(bench.model.draft === draft && draft.text == "写到一半")
    }
    @Test func 跳来前新增的也找得到() async throws {
        let bench = try await SettingsBench([company])
        await bench.open()
        try await bench.component?.save(reply)
        await bench.arrive("edit:\(reply.id.uuidString)")
        #expect(bench.model.draft?.original?.id == reply.id)
    }

    // MARK: 键盘

    @Test func 上下选_回车打开() async throws {
        let bench = try await SettingsBench([company, reply])
        await bench.open()
        bench.model.openSelected()
        #expect(bench.model.draft == nil)
        bench.model.move(1)
        #expect(bench.model.selection == company.id)
        bench.model.move(1); bench.model.move(1)
        #expect(bench.model.selection == reply.id)
        bench.model.openSelected()
        #expect(bench.model.draft?.original?.id == reply.id)
    }

    // MARK: 关着

    @Test func 关着时照样列出_只读() async throws {
        let bench = try await SettingsBench([company], isEnabled: false)
        let before = try Data(contentsOf: bench.file)
        bench.press("delete")
        await bench.open("new")
        #expect(!bench.model.isEnabled && !bench.model.canEdit && bench.model.rows.map(\.name) == ["公司地址"] && bench.model.draft == nil)
        bench.model.openNew(); bench.model.edit(company.id)
        await bench.model.delete(company.id)
        #expect(bench.model.draft == nil && bench.fakes.prompts.asked.isEmpty && bench.component == nil)
        #expect(try Data(contentsOf: bench.file) == before)
        // 目录没变就不再读；清掉以后读得出来是空的。
        try FileManager.default.removeItem(at: bench.folder)
        bench.context.changes.send()
        await bench.model.settled()
        #expect(bench.model.rows.isEmpty && bench.fakes.folders.existing(.content, of: "phrases.list") == nil)
    }
    @Test func 开着时关掉_再开启() async throws {
        let bench = try await SettingsBench([company])
        await bench.open()
        try await bench.bench.runtime.disable(["phrases.list"])
        await bench.model.settled()
        #expect(!bench.model.canEdit && bench.model.rows.count == 1 && bench.component == nil)
        try await bench.bench.runtime.enable(["phrases.list"])
        await bench.model.settled()
        #expect(bench.model.canEdit && bench.component != nil)
    }

    // MARK: 读不出来

    @Test func 读不出来时的两个按钮() async throws {
        let bench = try await SettingsBench()
        try Data("坏的".utf8).write(to: bench.file)
        await bench.open("new")
        #expect(bench.model.problem == .unreadable && !bench.model.canEdit && bench.model.draft == nil)
        bench.model.showInFinder()
        #expect(bench.fakes.files.revealed.map { $0.map(\.lastPathComponent) } == [["phrases.json"]])
        await bench.model.startOver()   // 按 Esc
        #expect(bench.fakes.prompts.asked.count == 1 && bench.model.problem == .unreadable)
        #expect(try Data(contentsOf: bench.file) == Data("坏的".utf8))
        bench.press("start")
        await bench.model.startOver()
        let names = try FileManager.default.contentsOfDirectory(atPath: bench.folder.path)
        #expect(bench.model.problem == nil && bench.model.canEdit && names.count == 1 && names[0].hasPrefix("phrases-damaged-"))
    }
    @Test func 新版存的只能看() async throws {
        let bench = try await SettingsBench()
        let data = Data(#"{"version":2,"phrases":[]}"#.utf8)
        try data.write(to: bench.file)
        await bench.open()
        bench.press("start")
        await bench.model.startOver()
        #expect(bench.model.problem == .tooNew && !bench.model.canEdit && bench.fakes.prompts.asked.isEmpty)
        #expect(try Data(contentsOf: bench.file) == data)
    }

    // MARK: 与搜索共用的实例

    @Test func 设置页开着时不丢内存() async throws {
        let bench = try await SettingsBench([company])
        await bench.open()
        let component = try #require(bench.component), session = UUID()
        await component.search("phrases", SearchRequest(session: session, text: "地址"), update: { _ in })?.value
        component.searchEnded(session)
        while let task = component.work.values.first { await task.value }
        var changed = company
        changed.title = "改过的"
        try await bench.shelf.save(changed)
        #expect(try await component.phrases().map(\.name) == ["公司地址"])   // 还是内存里那份
        bench.model.stop()
        while let task = component.work.values.first { await task.value }
        #expect(try await component.phrases().map(\.name) == ["改过的"])
    }
    @Test func 改完短语_开着的面板用新的() async throws {
        let bench = try await SettingsBench([company])
        await bench.open()
        let component = try #require(bench.component), session = UUID()
        func titles() async -> [String] {
            var found: [String] = []
            await component.search("phrases", SearchRequest(session: session, text: "地址"), update: { found = $0.items.map(\.title) })?.value
            return found
        }
        #expect(await titles() == ["公司地址"])
        bench.model.edit(company.id)
        bench.model.draft?.title = "老家地址"
        await bench.model.save()
        #expect(await titles() == ["老家地址"])
        bench.press("delete")
        await bench.model.delete(company.id)
        #expect(await titles() == [])
    }
}
