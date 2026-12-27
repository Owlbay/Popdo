import Contracts
import Foundation
@testable import SearchApps
import SwiftUI
import Testing
import ToolkitTestSupport

private let apps = "Packages/Toolkit/Sources/Plugins/Search/Apps", common = "Packages/Toolkit/Sources/Plugins/Search/Common", look = "Packages/Toolkit/Sources/Shared/Look"

/// 「应用」一组设置与它的两张面板。应用是测试造的，图标都是通用的那个。写法见 `Verification/Languages/README.md`。
@MainActor @Suite(.serialized, .enabled(if: Gallery.canDraw, "用 shots.sh 出图时才跑，拉长版还要传还没搬的目录")) struct 各语言出图 {
    private func draw(_ name: String, _ make: () throws -> Offscreen) throws {
        #expect(try Gallery.draw("SearchAppsTests-\(name)", from: [apps, common, look], made: ["Ledger", "Paper", "Meter", "Gone", "Tools", "warning", "lock", "led", "mt", "old"], make) == [], "\(name)")
    }

    @Test func 设置行与两张面板() async throws {
        let bench = AppsBench(), context = bench.bench.settingsContext(for: "search.apps"), model = AppsSettingsModel(context: context), paper = URL.homeDirectory.path + "/Applications/Paper.app"
        for path in ["/Applications/Ledger.app", "/Applications/Tools/Meter.app", "/Opt/Meter.app", paper] { bench.disk.put(path, id: path) }
        bench.settings = AppsSettings(folders: ["/Volumes/Tools"], aliases: [
            AliasRecord(alias: "led", path: "/Applications/Ledger.app", name: "Ledger", bundleID: nil), AliasRecord(alias: "led", path: paper, name: "Paper", bundleID: nil),
            AliasRecord(alias: "mt", path: "/Opt/Meter.app", name: "Meter", bundleID: nil), AliasRecord(alias: "old", path: "/Applications/Gone.app", name: "Gone", bundleID: nil),
        ])
        model.start()
        for (suffix, width) in [("", CGFloat(588)), ("-最窄", 362)] { try draw("应用" + suffix) { Offscreen.host(AppsSection(context: context), width: width) } }
        model.openFolders()
        #expect(await eventually { model.folders.allSatisfy { $0.count != nil } })
        try draw("应用文件夹") { Offscreen.host(AppFoldersSheet(model: model)) }
        model.sheet = nil; model.openAliases()
        #expect(await eventually { model.rows.map(\.state) == [.here, .here, .outside, .moved] })
        model.focus = nil
        try draw("别名") { Offscreen.host(AliasSheet(model: model)) }
        model.rows[2].text = "led"
        try draw("别名-三个同名") { Offscreen.host(AliasSheet(model: model)) }
        model.stop(); context.close()
    }
}
