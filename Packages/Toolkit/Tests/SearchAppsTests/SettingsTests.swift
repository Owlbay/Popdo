import Contracts
import Foundation
@testable import SearchApps
import SwiftUI
import Testing
import ToolkitTestSupport

/// 设置区的模型与两扇面板。界面用不显示的窗口排版。
@MainActor @Suite struct 应用设置区 {
    let bench = AppsBench(), context: SettingsContext, model: AppsSettingsModel
    private static let ledger = "/Applications/流水账.app", meter = "/Applications/量时照.app"
    init() {
        context = bench.bench.settingsContext(for: "search.apps")
        model = AppsSettingsModel(context: context)
        bench.settings = AppsSettings(aliases: [AliasRecord(alias: "lsz", path: Self.ledger, name: "流水账", bundleID: "ledger"),
                                                AliasRecord(alias: "zst", path: "/Applications/纸上谈.app", name: "纸上谈", bundleID: "paper")])
        model.start()
    }
    private func row(_ path: String) -> AppsSettingsModel.AliasRow? { model.rows.first { $0.path == path } }
    private func type(_ text: String, _ path: String) { model.rows[model.rows.firstIndex { $0.path == path }!].text = text }

    @Test func 打开别名面板只看那几个包_不列目录_移走的认得出来() async {
        #expect(model.settings.aliases.count == 2 && bench.disk.reads.isEmpty)
        model.openAliases()
        #expect(await eventually { self.row("/Applications/纸上谈.app")?.state == .moved && self.row(Self.ledger)?.place == "应用程序" })
        #expect(row(Self.ledger)?.state == .here && bench.disk.listed.isEmpty)
        #expect(bench.bench.instance(AppsComponent.self) == nil)   // 打开设置不创建实例
    }
    @Test func 写下的别名当场能搜到_清空与清除都去掉记录() async throws {
        #expect(try await bench.search("sj").isEmpty)
        bench.fakes.files.onPick = { _ in URL(filePath: Self.meter) }
        model.openAliases(); model.addApp()
        #expect(await eventually { self.model.focus == Self.meter && self.row(Self.meter)?.bundleID == "meter" })
        #expect(bench.settings.aliases.count == 2)   // 还没填，不存
        type("  sj ", Self.meter); model.commit(Self.meter)
        #expect(bench.settings.aliases.last == AliasRecord(alias: "sj", path: Self.meter, name: "量时照", bundleID: "meter"))
        #expect(try await bench.search("sj").map(\.id) == [Self.meter])
        type("", Self.meter); model.commit(Self.meter)
        #expect(bench.settings.aliases.count == 2 && row(Self.meter) != nil)
        model.remove(Self.ledger)
        #expect(bench.settings.aliases.map(\.alias) == ["zst"] && row(Self.ledger) == nil)
        type(String(repeating: "长", count: 40), Self.meter); model.closeAliases()   // 关面板也写，超长截断
        #expect(bench.settings.aliases.last?.alias.count == 32 && model.sheet == nil)
    }
    @Test func 重新关联换掉路径留着别名_已在列表里的不动() async {
        model.openAliases()
        bench.fakes.files.onPick = { _ in URL(filePath: Self.ledger) }
        model.relink("/Applications/纸上谈.app")
        #expect(await eventually { self.model.focus == Self.ledger })
        #expect(bench.settings.aliases.map(\.path) == [Self.ledger, "/Applications/纸上谈.app"])
        bench.fakes.files.onPick = { _ in URL(filePath: Self.meter) }
        model.relink("/Applications/纸上谈.app")
        #expect(await eventually { self.bench.settings.aliases.last == AliasRecord(alias: "zst", path: Self.meter, name: "量时照", bundleID: "meter") })
        #expect(await eventually { self.row(Self.meter)?.state == .here && self.row(Self.meter)?.place == "应用程序" })
    }
    @Test func 原处换成了别的应用_选同一条路径重新关联后又能搜到() async throws {
        // 不能用 lsz：文件名「流水账」没变，首字母就是它，应用换掉了照样按名称搜得到（APP-02），看不出别名有没有跟过去。
        bench.settings.aliases[0].alias = "jz"; context.changes.send()
        bench.disk.put(Self.ledger, "新账本", id: "other")
        model.openAliases()
        #expect(await eventually { self.row(Self.ledger)?.state == .moved })
        #expect(try await bench.search("jz").map(\.id).contains(Self.ledger) == false)
        bench.fakes.files.onPick = { _ in URL(filePath: Self.ledger) }
        model.relink(Self.ledger)
        #expect(await eventually { self.row(Self.ledger)?.state == .here && self.row(Self.ledger)?.name == "新账本" })
        #expect(bench.settings.aliases.first == AliasRecord(alias: "jz", path: Self.ledger, name: "新账本", bundleID: "other") && model.rows.count == 2)
        #expect(try await bench.search("jz").first?.id == Self.ledger)
    }
    @Test func 选到链接指向的本体_按列出来的那条路径存_不重复成两行() async throws {
        let link = "/Applications/浏览.app", real = "/Cryptex/浏览.app"
        bench.disk.put(link, id: "browser", real: real); bench.disk.put(real, id: "browser")
        bench.fakes.files.onPick = { _ in URL(filePath: real) }
        model.openAliases(); model.addApp()
        #expect(await eventually { self.row(link)?.place == "应用程序" && self.row(link)?.bundleID == "browser" })
        #expect(model.focus == link && row(link)?.state == .here && row(real) == nil)
        type("ll", link); model.commit(link)
        #expect(bench.settings.aliases.last == AliasRecord(alias: "ll", path: link, name: "浏览", bundleID: "browser"))
        #expect(try await bench.search("ll").map(\.id) == [link])
        model.focus = nil; model.addApp()
        #expect(await eventually { self.model.focus == link })
        model.focus = nil; model.relink("/Applications/纸上谈.app")
        #expect(await eventually { self.model.focus == link })
        #expect(model.rows.count == 3 && bench.settings.aliases.map(\.alias) == ["lsz", "zst", "ll"])
    }
    @Test func 已存的是本体路径时_位置写链接所在的文件夹_从搜索来也不另加一行() async {
        let link = "/Applications/浏览.app", real = "/Cryptex/浏览.app"
        bench.disk.put(link, id: "browser", real: real); bench.disk.put(real, id: "browser")
        bench.settings.aliases.append(AliasRecord(alias: "ll", path: real, name: "浏览", bundleID: "browser"))
        context.deliver("aliases:\(link)")
        #expect(model.rows.count == 3 && model.focus == real)
        #expect(await eventually { self.row(real)?.place == "应用程序" && self.row(real)?.state == .here })
    }
    @Test func 重复的别名说明一声_先说光标所在的那一行() {
        model.openAliases(); model.add(Self.meter)
        #expect(model.duplicate == nil)
        type("LSZ", Self.meter)
        #expect(model.duplicate == "「流水账」也用 LSZ，搜索时两个都会列出")
        model.focus = Self.ledger
        #expect(model.duplicate == "「量时照」也用 lsz，搜索时两个都会列出")
        model.add("/Applications/丙.app"); type("lsz", "/Applications/丙.app"); model.focus = Self.ledger
        #expect(model.duplicate == "「量时照」「丙」也用 lsz，搜索时都会列出")
    }
    @Test func 从搜索带着应用来_打开面板并停在那一行() {
        context.deliver("aliases:\(Self.meter)")
        #expect(model.sheet == .aliases && model.focus == Self.meter && row(Self.meter)?.text == "")
        context.deliver("aliases:\(Self.ledger)")
        #expect(model.focus == Self.ledger && model.rows.count == 3)
    }
    @Test func 不在应用文件夹里的应用说清楚() async {
        bench.disk.put("/Downloads/丁.app", id: "d")
        model.openAliases(); model.add("/Downloads/丁.app")
        #expect(await eventually { self.row("/Downloads/丁.app")?.state == .outside })
    }

    @Test func 应用文件夹能加能去掉_固定的三个去不掉_重复的不加() async {
        bench.disk.put("/Work/工具/甲.app", id: "a")
        bench.fakes.files.onPick = { _ in URL(filePath: "/Work/工具") }
        model.openFolders(); model.addFolder()
        #expect(await eventually { self.model.folders.map(\.count) == [0, 2, 1, 1] })
        #expect(model.folders.map(\.title) == ["系统", "应用程序", "个人 / 应用程序", "Work / 工具"] && model.folders.map(\.isFixed) == [true, true, true, false])
        model.addFolder(); #expect(await eventually { self.bench.fakes.files.picks.count == 2 })
        bench.fakes.files.onPick = { _ in URL(filePath: "/Applications") }
        model.addFolder(); #expect(await eventually { self.bench.fakes.files.picks.count == 3 })
        #expect(bench.settings.folders == ["/Work/工具"] && bench.settings.aliases.count == 2)   // 只改自己那个字段
        model.removeFolder("/Work/工具")
        #expect(bench.settings.folders.isEmpty && model.folders.count == 3)
    }
    @Test func 组件关着照样能改_关页后退订并停下在选的() async throws {
        try await bench.bench.runtime.disable(["search.apps"])
        model.openAliases(); model.remove(Self.ledger)
        #expect(bench.settings.aliases.count == 1)
        bench.fakes.files.panel = Gate()
        model.addApp(); #expect(await eventually { self.bench.fakes.files.picks.count == 1 })
        let rows = model.rows.count
        model.stop(); context.deliver("aliases:\(Self.meter)")
        #expect(model.rows.count == rows)
    }

    @Test func 常用的在前_能清能关_关了就不再记() async throws {
        let shown = Offscreen.host(AppsSection(model: model), width: 588)
        #expect(shown.labeled("清除应用的打开次数")?.isEnabled == false)
        try await bench.act("open", on: bench.search("量时照")[0])
        #expect(await eventually { shown.labeled("清除应用的打开次数")?.isEnabled == true })   // 设置页开着时也跟着变
        shown.labeled("清除应用的打开次数")?.press()
        #expect(bench.settings.opens.isEmpty && bench.settings.opens.isOn && bench.settings.aliases.count == 2)
        try await bench.act("open", on: bench.search("量时照")[0]); #expect(!bench.settings.opens.isEmpty)
        #expect(model.putsFrequentFirst); model.putsFrequentFirst = false
        try await bench.act("open", on: bench.search("量时照")[0])
        #expect(!model.putsFrequentFirst && bench.settings.opens.isEmpty && bench.settings.aliases.count == 2)
    }
    @Test func 设置行写数量_面板的尺寸与控件照画板() {
        let section = Offscreen.host(AppsSection(context: context), width: 588)
        #expect(section.size.height == 108)
        model.openFolders()
        let folders = Offscreen.host(AppFoldersSheet(model: model))
        #expect(folders.size.width == 460 && folders.elements.contains { $0.label == "固定，不能移除" })
        model.sheet = nil; model.openAliases()
        let aliases = Offscreen.host(AliasSheet(model: model)), labels = Set(aliases.elements.compactMap(\.label))
        #expect(aliases.size.width == 540 && labels.isSuperset(of: ["清除「流水账」的别名", "流水账的别名", "完成"]))
    }
}
