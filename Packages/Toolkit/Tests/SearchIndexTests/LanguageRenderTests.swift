import Contracts
import Foundation
import SearchCommon
@testable import SearchIndex
import SwiftUI
import Testing
import ToolkitTestSupport

private let index = "Packages/Toolkit/Sources/Plugins/Search/Index", common = "Packages/Toolkit/Sources/Plugins/Search/Common", look = "Packages/Toolkit/Sources/Shared/Look"

/// 「目录」一组里每种状态的一行，与「添加目录」。宽度见 `SearchFilesTests` 里的同名套件。写法见 `scripts/languages/README.md`。
@MainActor @Suite(.serialized, .enabled(if: Gallery.canDraw, "用 shots.sh 出图时才跑，拉长版还要传还没搬的目录")) struct 各语言出图 {
    private let bench = IndexBench(), context: SettingsContext, model: FoldersModel
    private let home = URL.homeDirectory.path

    private let places = FakePlaces()

    init() {
        context = bench.bench.settingsContext(for: "search.files")
        model = FoldersModel(context: context, volumes: bench.world, disk: places)
    }
    private func draw(_ name: String, made: [String] = [], _ make: () throws -> Offscreen) throws {
        #expect(try Gallery.draw("SearchIndexTests-\(name)", from: [index, common, look, "Packages/Toolkit/Sources/Core/Contracts"], made: [home + "/Documents/Contracts", "Contracts", ".git", "node_modules", ".build", "warning", "error"] + made, make) == [], "\(name)")
    }
    private func with(_ settings: FilesSettings, _ change: (inout FilesSettings) -> Void) -> FilesSettings { var settings = settings; change(&settings); return settings }
    private func row(_ display: RootStatus.Display, _ change: (inout RootStatus) -> Void = { _ in }) -> RootStatus {
        var row = RootStatus(id: UUID(), title: "Contracts", path: "/Volumes/Contracts", display: display, count: 21_400)
        change(&row)
        return row
    }

    @Test func 每种状态的一行() throws {
        let calendar = Calendar.current, today = calendar.startOfDay(for: .now)
        func at(_ days: Int, _ hour: Int) -> Date { calendar.date(byAdding: DateComponents(day: days, hour: hour, minute: 5), to: today)! }
        let unread = [RootStatus.Unreadable.Folder(path: home + "/Desktop", reason: .unauthorized), .init(path: "/Volumes/Contracts/Contracts", reason: .forbidden), .init(path: "/Volumes/Contracts", reason: .failed)]
        let groups: [(String, [RootStatus])] = [
            ("正常", [row(.current) { $0.bytes = 9_300_000; $0.checkedAt = at(0, 9) }, row(.current) { $0.bytes = 400_000; $0.checkedAt = at(-1, 21) }, row(.current) { $0.count = 1; $0.bytes = 1; $0.checkedAt = at(-6, 9) },
                    row(.current) { $0.checkedAt = calendar.date(from: DateComponents(year: 2025, month: 3, day: 1)) }]),
            ("在做", [row(.scanning), row(.rebuilding) { $0.total = 36_900 }, row(.checking), row(.paused)] + DeferralReason.allCases.map { row(.deferred($0)) }),
            ("要处理", [row(.offline), row(.denied), row(.missing), row(.full), row(.failed), row(.newer), row(.unreadable), row(.unreadable) { $0.unreadable = .init(count: 1, folders: [unread[0]]) },
                     row(.unreadable) { $0.unreadable = .init(count: 1200, folders: [unread[1]]) }, row(.unreadable) { $0.unreadable = .init(count: 3, folders: unread) }]),
        ]
        // 早于昨天的只写日期，系统给的，没有别的字。
        let dates = groups.flatMap(\.1).compactMap(\.checkedAt).map { FolderText.time($0) }.filter { !$0.contains(":") }
        for (name, rows) in groups {
            for (suffix, width) in [("", CGFloat(588)), ("-最窄", 362)] {
                try draw("目录-\(name)\(suffix)", made: dates) { Offscreen.host(VStack(spacing: 0) { ForEach(rows) { FolderRow(row: $0, model: model) } }.frame(width: width)) }
            }
        }
        try draw("没有目录") { Offscreen.host(FoldersSection(model), width: 588) }
    }
    @Test func 恢复默认的按钮() async throws {
        let relative = String(home.dropFirst())
        for (name, others) in [("有", ["Contracts", "Archive"]), ("没有", [])] {
            try context.preferences.save(with(FilesSettings()) { $0.roots = [RootRecord(title: "个人", path: home, volume: "主盘", relative: relative)] + others.map { RootRecord(title: $0, path: "/Volumes/\($0)", volume: $0, relative: "") } })
            let model = FoldersModel(context: context, volumes: bench.world, disk: places)
            for (suffix, width) in [("", CGFloat(588)), ("-最窄", 362)] { try draw("恢复按钮-\(name)\(suffix)", made: others) { Offscreen.host(FoldersSection(model).frame(width: width)) } }
        }
    }
    @Test func 添加目录() throws {
        model.add()
        try draw("添加目录") { Offscreen.host(AddFolderSheet(model: model)) }
        model.draft?.folder = RootRecord(title: "Contracts", path: home + "/Documents/Contracts", volume: "v", relative: "w")
        try draw("添加目录-选了") { Offscreen.host(AddFolderSheet(model: model)) }
        model.draft = nil; context.close()
    }
    @Test func 添加目录的现成位置() async throws {
        let long = "GoogleDrive-" + String(repeating: "someone.with.a.long.name", count: 3) + "@example.com"
        let made = ["OneDrive-Personal", long]
        for name in made { bench.world.make("\(ReadyPlaces.cloudStorage)/\(name)/Contracts") }
        places.drives = made
        model.add()
        #expect(await eventually { model.choices.count == 3 })
        for (name, suffix) in [("OneDrive-Personal", "网盘"), (long, "长名")] {
            model.choose("\(ReadyPlaces.cloudStorage)/\(name)"); await model.work?.value
            #expect(model.draft?.folder != nil)
            try draw("添加目录-\(suffix)", made: made) { Offscreen.host(AddFolderSheet(model: model)) }
        }
        model.draft?.folder = RootRecord(title: "Contracts", path: home + "/Documents/Contracts/" + long + "/Contracts", volume: "v", relative: "w"); model.draft?.place = nil
        try draw("添加目录-深目录", made: made) { Offscreen.host(AddFolderSheet(model: model)) }
        model.draft = nil; context.close()
    }
}
