import Contracts
import Foundation
import SearchCommon
@testable import SearchFiles
import SwiftUI
import Testing
import ToolkitTestSupport

/// 设置区。界面用不显示的窗口排版。
@MainActor @Suite struct 文件设置区 {
    let bench = FilesBench()
    @Test func 改设置只动自己那一项_有实例就当场生效_没有不去建() async throws {
        try bench.addRoots()
        let model = FilesSettingsModel(context: bench.bench.settingsContext(for: "search.files"))
        model.start()
        model.searchesContent = true
        #expect(bench.settings.searchesContent && bench.settings.roots.count == 2 && bench.bench.instance(FilesComponent.self) == nil)
        _ = try await bench.component()
        model.excludes.append(.suffix("tmp"))
        #expect(bench.index.applied.last?.excludes.last == .suffix("tmp") && bench.settings.searchesContent && bench.settings.roots.count == 2)
        bench.spotlight.set { $0.missing = nil }
        let answer = try await bench.search("甲")
        answer.last?.controls.first?.toggle()   // 面板上关掉，开着的页面跟着变
        #expect(!model.searchesContent)
        model.stop()
        try await bench.bench.runtime.disable(["search.files"])
        model.excludes.removeAll { $0 == .hidden }
        #expect(!bench.settings.excludes.contains(.hidden))
    }
    @Test func 常用的在前_能清能关_索引不对账() async throws {
        try bench.addRoots()
        _ = try await bench.component()
        bench.disk.folder(FilesBench.work)
        let path = FilesBench.work + "/甲.md", applied = bench.index.applied.count
        bench.disk.put(path, .found(FileFacts(kind: .file, device: 1, inode: 9)))
        bench.spotlight.set { $0.names = [[file(path)]] }
        let model = FilesSettingsModel(context: bench.bench.settingsContext(for: "search.files"))
        model.start()
        #expect(model.putsFrequentFirst && model.settings.opens.isEmpty)
        try await bench.act("open", on: bench.search("甲").items[0])
        #expect(!model.settings.opens.isEmpty)   // 开着的页面跟着变
        model.clearOpens(); #expect(bench.settings.opens.isEmpty && bench.settings.opens.isOn)
        try await bench.act("open", on: bench.search("甲").items[0]); #expect(!bench.settings.opens.isEmpty)
        model.putsFrequentFirst = false
        try await bench.act("open", on: bench.search("甲").items[0])
        #expect(!model.putsFrequentFirst && bench.settings.opens.isEmpty && bench.settings.roots.count == 2)
        #expect(bench.index.applied.count == applied)
    }
    @Test func 页面照画板_点标签的叉就去掉() async throws {
        bench.settings.excludes = [.hidden, .name(".git"), .name("node_modules"), .name(".build"), .suffix("tmp")]
        let context = bench.bench.settingsContext(for: "search.files")
        let section = Offscreen.host(FilesSection(context: context), width: 588)
        #expect(section.size.width == 588 && (216...270).contains(section.size.height))
        #expect(section.words.contains("混合搜索") && section.words.contains("仅独立索引"), "\(section.words)")
        let page = Offscreen.host(ExcludeSection(context: context), width: 588)
        #expect(page.size.height == 125)   // 组名 22、间距 6、标签 46、分隔线、内置规则一行 50
        let remove = try #require(page.elements.first { $0.label == "去掉「*.tmp」" })
        #expect(page.elements.map(\.label).contains("添加排除项"))
        remove.press()
        #expect(bench.settings.excludes.last == .name(".build"))
        bench.settings.excludes = (0..<20).map { .name("目录\($0)") } + [.path("/" + String(repeating: "很长的目录/", count: 30))]
        let many = Offscreen.host(ExcludeSection(context: context).frame(width: 588))
        #expect(many.size.width == 588 && many.size.height > 125 + 34 * 2)
    }
    @Test func 编辑控件的勾选与规则对得上() {
        var rules = ExcludeRule.defaults
        let binding = Binding { rules } set: { rules = $0 }
        let editor = Offscreen.host(ExcludeEditor(rules: binding))
        func box(_ name: String) -> Offscreen.Element? { editor.elements.first { $0.label == name && $0.role == .checkBox } }
        box(".git、node_modules、.build")?.press()
        #expect(rules == [.hidden, .packages])
        box("隐藏文件夹")?.press()
        #expect(rules == [.packages])
        #expect(editor.elements.first { $0.label == "添加排除项" && $0.role == .button }?.isEnabled == false)
    }
    /// 一行念出来的字。
    private func texts(_ page: Offscreen) -> [String] { page.elements.compactMap { $0.value as? String ?? $0.label } }

    @Test func 开关一组当场生效_核对时写正在核对_关着时只存下不写数量() async throws {
        try bench.addRoots()
        let context = bench.bench.settingsContext(for: "search.files"), model = FilesSettingsModel(context: context)
        model.start()
        #expect(model.skippedTotal == nil && !model.isChecking)
        model.set(.go, false)
        #expect(bench.settings.offCacheGroups == [.go] && bench.settings.roots.count == 2 && bench.bench.instance(FilesComponent.self) == nil)
        bench.index.skipped = [.web: 1200, .rust: 12]
        _ = try await bench.component()   // 开启时照存下的来
        #expect(bench.index.applied.last?.offCacheGroups == [.go])
        context.changes.send()
        #expect(model.skippedTotal == 1212 && model.skipped(by: .rust) == 12)
        let row = Offscreen.host(CachesRow(model: model) {}, width: 588)
        #expect(row.size.height == 50 && texts(row).contains { $0.contains("略过了 1,212 个文件夹") }, "\(texts(row))")
        model.set(.rust, false)
        #expect(bench.index.applied.last?.offCacheGroups == [.go, .rust])
        try bench.addRoots(.checking)
        #expect(model.isChecking)
        #expect(await eventually { texts(row).contains { $0.contains("正在核对") } && !texts(row).contains { $0.contains("略过了") } })
        bench.index.roots[0].display = .current
        bench.index.skipped = [.web: 1200]
        #expect(!model.isChecking && model.skippedTotal == 1200)
        model.set(.rust, true); model.set(.go, true)
        #expect(bench.settings.offCacheGroups.isEmpty && model.isOn(.rust))
        // 库读不出来时的 0 个不是真的。
        bench.index.skipped = [:]; #expect(model.skippedTotal == 0)
        bench.index.roots[0].display = .newer; #expect(model.skippedTotal == nil)
        bench.index.roots = []; #expect(model.skippedTotal == nil)
        try bench.addRoots(); #expect(model.skippedTotal == 0)
        model.stop()
        bench.index.skipped = [.web: 1]; #expect(model.skippedTotal == 0)   // 页面看不见就不跟
        model.start(); #expect(model.skippedTotal == 1)
        try await bench.bench.runtime.disable(["search.files"])
        context.changes.send()
        #expect(model.skippedTotal == nil)
    }
    @Test func 没核对完不写0个_暂停时合计与各行一致_暂缓时写原因() async throws {
        bench.settings.offCacheGroups = [.go]
        try bench.addRoots()
        _ = try await bench.component()
        bench.index.skipped = [.web: 5, .rust: 12]
        let model = FilesSettingsModel(context: bench.bench.settingsContext(for: "search.files"))
        model.start()
        // 逐种状态都排一遍会占满主线程，挤到并行着的、掐时间的用例：各状态看数，画面只看暂停的一行。
        func counts() -> [Int] { CacheRule.Group.allCases.compactMap { model.skipped(by: $0) } }
        #expect(counts() == [5, 0, 12] + Array(repeating: 0, count: 6) && model.skippedTotal == 17)
        for display in [RootStatus.Display.checking, .scanning, .rebuilding, .paused, .deferred(.recording), .offline, .full] {
            bench.index.roots[0].display = display
            model.set(.go, true)
            #expect(counts() == [5, 12] && model.skippedTotal == 17, "\(display)：\(counts())")
            model.set(.go, false)
        }
        // 有文件夹读不了也算看完了。
        bench.index.roots[0].display = .unreadable; #expect(counts().count == 9 && model.deferral == nil)
        // 暂停时关掉的一组还留在索引里，合计不算它；只剩它就不写。
        bench.index.roots[0].display = .paused
        model.set(.go, true); model.set(.rust, false)
        let line = Offscreen.host(CacheGroupRow(model: model, group: .python, isOpen: .constant(false)), width: 420), row = Offscreen.host(CachesRow(model: model) {}, width: 588)
        #expect(!texts(line).contains { $0.hasSuffix(" 个") } && texts(row).contains { $0.contains("略过了 5 个文件夹") }, "\(texts(row))")
        model.set(.web, false); #expect(model.skippedTotal == nil)
        model.set(.web, true)
        bench.index.roots[0].display = .deferred(.recording)
        #expect(await eventually { texts(row).contains { $0.contains("录屏结束后继续") } && !texts(row).contains { $0.contains("略过了") } }, "\(texts(row))")
        model.stop()
    }
    @Test func 自己的规则也写着同名的_关掉内置的才说() {
        func isBlocked(_ group: CacheRule.Group, _ rules: ExcludeRule...) -> Bool { CacheRuleText.isBlocked(group, by: rules) }
        #expect(isBlocked(.go, .name("Vendor")) && isBlocked(.other, .name("vendor")) && !isBlocked(.rust, .name("vendor")) && !isBlocked(.go, .suffix("vendor"), .hidden, .packages))
        #expect(isBlocked(.cpp, .name("build-x86")) && isBlocked(.python, .name("甲.egg-info")) && isBlocked(.web, .name(".yarn")) && isBlocked(.apple, .name("Carthage")))
        let home = URL.homeDirectory.path
        #expect(isBlocked(.rust, .path(home + "/.cargo")) && isBlocked(.rust, .path(home + "/.cargo/Git")) && !isBlocked(.rust, .path(home + "/.cargo/gi"), .path("/w/target")))
        #expect(CacheRule.Group.allCases.allSatisfy { !CacheRuleText.isBlocked($0, by: ExcludeRule.defaults) })   // 默认的几条不是用户加的
        bench.settings.excludes.append(.name("vendor"))
        let model = FilesSettingsModel(context: bench.bench.settingsContext(for: "search.files"))
        #expect(!model.isStillBlocked(.go))
        model.set(.go, false); #expect(model.isStillBlocked(.go) && !model.isStillBlocked(.other))
        model.excludes.removeAll { $0 == .name("vendor") }; #expect(!model.isStillBlocked(.go))
    }
    @Test func 每一组认什么照规则表写() {
        #expect(CacheRuleText.lines(.rust) == ["target：旁边有 Cargo.toml，或里面有 .rustc_info.json", "~/.cargo/registry、~/.cargo/git、~/.rustup/toolchains"])
        #expect(CacheRuleText.lines(.go) == ["vendor：旁边有 go.mod 或 go.work，且里面有 modules.txt", "~/go/pkg/mod"])
        #expect(CacheRuleText.lines(.cpp) == ["CMakeFiles、vcpkg_installed、.cache/clangd、cmake-build-*", "build、out、build-*：里面有 CMakeCache.txt，且没有 CMakeLists.txt"])
        #expect(CacheRuleText.lines(.game) == ["Library、Temp、Obj、Logs、MemoryCaptures（分大小写）：旁边有 Assets 和 ProjectSettings/ProjectVersion.txt", "DerivedDataCache、.godot"])
        let web = CacheRuleText.lines(.web), jvm = CacheRuleText.lines(.jvm), other = CacheRuleText.lines(.other)
        #expect(web.contains("dist，第一层的文件照收：旁边有 package.json") && web.contains("build：旁边有 package.json，且里面有 asset-manifest.json 或 index.html"))
        #expect(web.contains("coverage：里面有 lcov.info、coverage-final.json、coverage-summary.json、clover.xml 或 lcov-report"))
        #expect(jvm.first == ".gradle、.kotlin、.cxx、.externalNativeBuild，不含 ~/.gradle 自己" && jvm.contains("out：旁边有 .idea，且里面有 production"))
        #expect(CacheRuleText.lines(.apple).contains("任意名称：里面有 ModuleCache.noindex 或 CompilationCache.noindex，且没有 *.xcodeproj、*.xcworkspace、Package.swift"))
        #expect(other.contains("任意名称：里面有 CACHEDIR.TAG") && other.contains("obj：里面有 project.assets.json"))
        // 一条不漏，也没有空的。
        for group in CacheRule.Group.allCases {
            let lines = CacheRuleText.lines(group)
            #expect(lines.count == CacheRule.all.filter { $0.group == group }.flatMap(\.cases).count && Set(lines).count == lines.count && !lines.contains { $0.isEmpty || $0.hasSuffix("：") })
        }
    }
    @Test func 十组的面板照画板_点开看规则_关掉只动那一组() async throws {
        bench.settings.excludes.append(.name("vendor"))
        try bench.addRoots()
        _ = try await bench.component()
        bench.index.skipped = [.web: 1148, .go: 3]
        let model = FilesSettingsModel(context: bench.bench.settingsContext(for: "search.files"))
        model.start()
        var closed = 0
        let sheet = Offscreen.host(CachesSheet(model: model) { closed += 1 })
        // 内边距 40、标题 21、按钮 28、两处间距 32、十行 40 与九条分隔线。
        #expect(sheet.size == CGSize(width: 460, height: 530), "\(sheet.size)")
        let switches = sheet.elements.filter { [.checkBox, .init(rawValue: "AXSwitch")].contains($0.role) }.compactMap(\.label)
        #expect(switches == ["网页前端", "Python", "Rust", "Go", "Java 与安卓", "苹果平台", "C 与 C++", "Flutter", "游戏引擎", "其他工具"])
        #expect(texts(sheet).filter { $0.hasSuffix(" 个") } == ["1,148 个", "0 个", "0 个", "3 个"] + Array(repeating: "0 个", count: 6))
        sheet.elements.first { $0.label == "Rust的规则" && $0.role == .button }?.press()
        #expect(await eventually { texts(sheet).contains("target：旁边有 Cargo.toml，或里面有 .rustc_info.json") })
        sheet.elements.first { $0.label == "Go" && $0.role != .group }?.press()
        #expect(bench.settings.offCacheGroups == [.go] && bench.index.applied.last?.offCacheGroups == [.go])
        #expect(await eventually { texts(sheet).contains("已收起，你自己的规则也在挡它") && texts(sheet).filter { $0.hasSuffix(" 个") }.count == 9 })
        sheet.elements.first { $0.label == "完成" }?.press()
        #expect(closed == 1)
        // 全点开也不会比屏幕高。
        #expect(Offscreen.host(CachesSheet(model: model, opened: Set(CacheRule.Group.allCases)) {}).size.height == 641)
        model.stop()
    }
    @Test func 终端应用能换_不在了回到默认_偏好留着_索引不对账() async throws {
        try bench.addRoots()
        _ = try await bench.component()
        let applied = bench.index.applied.count, own = "/应用/甲终端.app"
        bench.disk.put(own, .found(FileFacts(kind: .folder)))
        let model = FilesSettingsModel(context: bench.bench.settingsContext(for: "search.files"))
        model.start()
        #expect(model.terminal == nil)
        model.chooseTerminal(); await model.work?.value   // 取消
        #expect(model.terminal == nil && bench.settings.terminal == nil)
        bench.fakes.files.onPick = { _ in URL(filePath: own) }
        model.chooseTerminal(); await model.work?.value
        #expect(bench.settings.terminal?.path == own && model.terminal?.title == "甲终端" && bench.settings.roots.count == 2)
        if case .application? = bench.fakes.files.picks.last?.kind {} else { Issue.record("应当只让选应用") }
        bench.disk.put(own, .missing)
        model.stop(); model.start()
        #expect(await eventually { model.terminal == nil })
        #expect(bench.settings.terminal?.path == own)
        bench.disk.put(own, .found(FileFacts(kind: .folder)))   // 盘又接上了
        model.stop(); model.start()
        #expect(await eventually { model.terminal?.title == "甲终端" })
        // 页面开着时不在，装回来后选回同一个：路径没变，也要认出来。
        bench.disk.put(own, .missing)
        model.stop(); model.start()
        #expect(await eventually { model.terminal == nil })
        bench.disk.put(own, .found(FileFacts(kind: .folder)))
        model.chooseTerminal(); await model.work?.value
        #expect(model.terminal?.title == "甲终端")
        // 选的就是系统那个，等于没换。
        bench.fakes.files.onPick = { _ in URL(filePath: "/System/Applications/Utilities/Terminal.app") }
        model.chooseTerminal(); await model.work?.value
        #expect(bench.settings.terminal == nil && model.terminal == nil && bench.index.applied.count == applied)
    }

    // MARK: 恢复默认

    @Test func 不查找与默认相同就没有恢复按钮_次序不算() async throws {
        let context = bench.bench.settingsContext(for: "search.files")
        bench.settings.excludes = ExcludeRule.defaults.reversed()
        #expect(!FilesSettingsModel(context: context).isRestorable)
        #expect(Offscreen.host(ExcludeSection(context: context), width: 588).labeled("恢复默认…") == nil)
        let changes: [(String, (inout FilesSettings) -> Void)] = [
            ("去掉「*.tmp」「vendor」。", { $0.excludes += [.suffix("tmp"), .name("vendor")] }),
            ("加回「隐藏文件夹」。", { $0.excludes.removeAll { $0 == .hidden } }),
            ("打开全部开发缓存规则。", { $0.offCacheGroups = [.go] }),
            ("去掉「*.tmp」「vendor」，加回「隐藏文件夹」，打开全部开发缓存规则。", { $0.excludes = ExcludeRule.defaults.dropFirst() + [.suffix("tmp"), .name("vendor")]; $0.offCacheGroups = [.go, .web] }),
            ("去掉「a」「b」「c」等 4 个，加回「隐藏文件夹」「.git」「node_modules」等 5 个。", { $0.excludes = ["a", "b", "c", "d"].map { .name($0) } }),
        ]
        for (detail, change) in changes {
            var settings = FilesSettings(); change(&settings); bench.settings = settings
            let model = FilesSettingsModel(context: context)
            #expect(model.isRestorable)
            model.restore(); await model.work?.value
            #expect(bench.fakes.prompts.asked.last?.detail == detail && bench.settings == settings)   // 没答应就不改
        }
        #expect(Set(bench.fakes.prompts.asked.map(\.title)) == ["「不查找」恢复默认？"] && bench.fakes.prompts.asked[0].buttons.map(\.title) == ["取消", "恢复默认"])
        let page = Offscreen.host(ExcludeSection(context: context), width: 588)
        let restore = try #require(page.labeled("恢复默认…")), plus = try #require(page.labeled("添加排除项"))
        #expect(restore.frame.maxX + 8 == plus.frame.minX && restore.frame.size == plus.frame.size)
        let count = bench.fakes.prompts.asked.count
        restore.press(); restore.press()
        #expect(await eventually { bench.fakes.prompts.asked.count > count })
        #expect(bench.fakes.prompts.asked.count == count + 1)
    }
    @Test func 不查找恢复默认_一次写完_别的偏好都不动_问的时候新加的留着() async throws {
        try bench.addRoots()
        _ = try await bench.component()
        let place = SavedPlace(VolumeSpot(volume: "v", relative: "a"), path: "/资料/甲")
        var settings = bench.settings
        settings.excludes = [.name("vendor"), .packages]; settings.offCacheGroups = [.go, .web]; settings.searchesContent = true
        settings.terminal = URL(filePath: "/应用/甲终端.app"); settings.aliases = [FolderAlias(place: place, alias: "jia")]
        settings.pins = [PinnedFile(place: place, isFolder: true, pinnedAt: Date(timeIntervalSince1970: 1_790_000_000))]
        settings.opens.isOn = false
        bench.settings = settings
        let context = bench.bench.settingsContext(for: "search.files"), model = FilesSettingsModel(context: context), applied = bench.index.applied.count, preferences = bench.preferences
        model.start()
        bench.fakes.prompts.answer = { _ in
            _ = try? FilesSettings.edit(preferences) { $0.excludes.append(.suffix("log")) }
            return Answer(button: "ok")
        }
        model.restore(); model.restore(); await model.work?.value
        #expect(bench.fakes.prompts.asked.count == 1)
        settings.excludes = ExcludeRule.defaults + [.suffix("log")]; settings.offCacheGroups = []
        #expect(bench.settings == settings && model.settings == settings && bench.index.applied.count == applied + 1)
        bench.fakes.prompts.answer = { _ in Answer(button: "ok") }
        model.restore(); await model.work?.value
        #expect(bench.settings.excludes == ExcludeRule.defaults && !model.isRestorable)
        model.stop()
    }
    @Test func 不查找恢复默认存不下_什么都不改() async {
        var settings = FilesSettings(); settings.excludes = [.name("vendor")]; settings.offCacheGroups = [.go]
        let memory = MemoryPreferences(try? JSONEncoder().encode(settings)), context = bench.bench.settingsContext(for: "search.files")
        memory.canSave = false
        let model = FilesSettingsModel(context: context.replacing(preferences: memory, prompts: context.prompts, permissions: context.permissions, shortcuts: context.shortcuts))
        bench.fakes.prompts.answer = { _ in Answer(button: "ok") }
        model.restore(); await model.work?.value; await model.work?.value
        #expect(bench.fakes.prompts.asked.map(\.title) == ["「不查找」恢复默认？", "没有保存"] && FilesSettings.load(memory) == settings && model.isRestorable)
    }
    @Test func 不查找恢复默认的询问_英文() async {
        await #expect(processExitsWith: .success) {
            setenv("POPDO_LANGUAGE", "en", 1)
            await Task { @MainActor in
                let bench = FilesBench()
                bench.settings.excludes = ExcludeRule.defaults.dropFirst() + [.suffix("tmp"), .name("vendor")]; bench.settings.offCacheGroups = [.go]
                let model = FilesSettingsModel(context: bench.bench.settingsContext(for: "search.files"))
                model.restore(); await model.work?.value
                bench.settings.excludes = ExcludeRule.defaults + ["a", "b", "c", "d"].map { .name($0) }; bench.settings.offCacheGroups = []
                model.restore(); await model.work?.value
                let asked = bench.fakes.prompts.asked
                #expect(asked.map(\.title) == ["Restore Default Exclusions?", "Restore Default Exclusions?"] && asked[0].buttons.map(\.title) == ["Cancel", "Restore Default"])
                #expect(asked.map(\.detail) == ["Removes “*.tmp” and “vendor”. Adds back “Hidden Folders”. Turns on all developer cache rules.", "Removes “a”, “b”, “c”, and others (4 in total)."])
            }.value
        }
    }
}
