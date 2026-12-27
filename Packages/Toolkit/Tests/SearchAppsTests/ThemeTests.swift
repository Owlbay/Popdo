import Contracts
import Foundation
@testable import SearchApps
import SwiftUI
import Testing
import ToolkitTestSupport

@MainActor @Suite(.serialized) struct 应用设置换主题 {
    @Test func 设置行与两张面板() async {
        let bench = AppsBench(), context = bench.bench.settingsContext(for: "search.apps"), model = AppsSettingsModel(context: context)
        bench.settings = AppsSettings(aliases: [AliasRecord(alias: "lsz", path: "/Applications/流水账.app", name: "流水账", bundleID: "ledger"), AliasRecord(alias: "lsz", path: "/Applications/纸上谈.app", name: "纸上谈", bundleID: "paper")])
        model.start()
        #expect(await themeFaults("设置行") { Offscreen.host(AppsSection(context: context), width: 588).window } == [])
        model.openFolders()
        #expect(await themeFaults("应用文件夹", onPage: true) { Offscreen.host(AppFoldersSheet(model: model)).window } == [])
        model.sheet = nil; model.openAliases()
        #expect(await eventually { model.rows.contains { $0.state == .moved } })
        model.focus = nil   // 输入光标一闪一闪，两次拍到的不一样
        #expect(await themeFaults("别名", onPage: true) { Offscreen.host(AliasSheet(model: model)).window } == [])
        #expect(await fieldFaults(in: Offscreen.host(AliasSheet(model: model)).window) == [])
        model.stop(); context.close()
    }
}
