import AppKit
import Contracts
@testable import SearchApps
import SearchCommon
import Testing
import ToolkitTestSupport

@MainActor @Suite struct 应用搜索 {
    let bench = AppsBench()
    private let shared = "/Applications/流水账.app"
    private func alias(_ alias: String, _ path: String, id: String? = "ledger") -> AliasRecord { AliasRecord(alias: alias, path: path, name: "流水账", bundleID: id) }

    // MARK: 找到与打开（A03）

    @Test func 别名与拼音找到同名应用里指定的那一份_打开定位复制用的是同一条路径() async throws {
        bench.settings = AppsSettings(aliases: [alias("wx", AppsBench.personal)])
        let found = try await bench.search("wx")
        #expect(found.map(\.id) == [AppsBench.personal] && found[0].level == 0)
        #expect(found[0].accessories == [.text("1.9.0"), .tag("wx")] && found[0].subtitle == "个人 / 应用程序" && found[0].icon == .file(URL(filePath: AppsBench.personal)))
        try await bench.act("open", on: found[0])
        try await bench.act("reveal", on: found[0])
        try await bench.act("copyPath", on: found[0])
        #expect(bench.workspace.calls == [.open(AppsBench.personal, newInstance: false)])
        #expect(bench.fakes.files.revealed == [[URL(filePath: AppsBench.personal)]] && bench.text.written == [AppsBench.personal])

        let both = try await bench.search("lsz")   // 画板 BaseSearchApp：同名两份各占一行，再是同首字母的另一个
        #expect(both.map(\.id) == [shared, AppsBench.personal, "/Applications/量时照.app"])
        #expect(both.map(\.level) == [2, 2, 2] && both.map(\.subtitle) == ["应用程序", "个人 / 应用程序", "应用程序"])
        #expect(both.map(\.accessories) == [[.text("2.4.1")], [.text("1.9.0")], [.text("3.0")]])
        #expect(try await bench.search("liushui").count == 2)
        #expect(try await bench.search("ledger").map(\.id) == [shared])
        #expect(try await bench.search("不存在").isEmpty)
    }
    @Test func 动作的次序_按键与图标() async throws {
        let actions = try await bench.search("量时照")[0].actions
        #expect(actions.map(\.title) == ["打开", "在访达中显示", "复制路径", "设置别名…"])
        #expect(actions.map(\.key) == [nil, KeyCombo(36, .command), KeyCombo(8, [.option, .command]), nil])
        let symbols = actions.map(\.symbol) + AppsComponent.manifest.actions.map(\.symbol) + [AppsComponent.manifest.symbol]
        #expect(symbols.allSatisfy { NSImage(systemSymbolName: $0, accessibilityDescription: nil) != nil })
    }
    @Test func 设置别名带着这个应用去设置_管理别名只打开面板() async throws {
        let item = try await bench.search("量时照")[0]
        try await bench.act("alias", on: item)
        try await bench.bench.run("search.apps.aliases", from: .search)
        #expect(bench.fakes.reveal.targets == [.feature("search", anchor: "apps", argument: "aliases:/Applications/量时照.app"), .feature("search", anchor: "apps", argument: "aliases")])
    }
    @Test func 重复的别名并列列出() async throws {
        bench.settings = AppsSettings(aliases: [alias("sj", shared), AliasRecord(alias: "SJ", path: "/Applications/量时照.app", name: "量时照", bundleID: "meter")])
        let found = try await bench.search("sj")
        #expect(found.map(\.title) == ["流水账", "量时照"] && found.map(\.level) == [0, 0])
    }

    // MARK: 几份同时在跑（APP-04）

    @Test func 同一包标识已从别处在跑时带新实例打开_自己在跑就不再另起() async throws {
        let mine = try await bench.search("流水账")[0]
        bench.workspace.copies["ledger"] = [AppsBench.personal]
        try await bench.act("open", on: mine)
        bench.workspace.copies["ledger"] = [shared]
        try await bench.act("open", on: mine)
        bench.workspace.copies["ledger"] = [AppsBench.personal, shared]
        try await bench.act("open", on: mine)
        #expect(bench.workspace.calls == [.open(shared, newInstance: true), .open(shared, newInstance: false), .open(shared, newInstance: false)])
    }
    @Test func 两份都在跑而没能带到前面时照实报_不再开一个() async throws {
        let mine = try await bench.search("流水账")[0]
        bench.workspace.copies["ledger"] = [AppsBench.personal, shared]
        bench.workspace.failure = .failed(.file, "打不开")
        await #expect(throws: ActionError.failed(.file, "打不开")) { try await bench.act("open", on: mine) }
        #expect(bench.workspace.calls == [.open(shared, newInstance: false)])
    }
    @Test func 列出来的是链接时按本体认在跑的那一份() async throws {
        bench.disk.put("/Applications/浏览.app", id: "browser", real: "/Cryptex/浏览.app")
        let item = try await bench.search("浏览")[0]
        #expect(item.id == "/Applications/浏览.app")
        bench.workspace.copies["browser"] = ["/Cryptex/浏览.app"]
        try await bench.act("open", on: item)
        #expect(bench.workspace.calls == [.open("/Cryptex/浏览.app", newInstance: false)])
    }
    @Test func 交给系统时不许拿别处在跑的顶替() {
        for newInstance in [false, true] {
            let options = SystemWorkspace.options(newInstance: newInstance)
            #expect(!options.allowsRunningApplicationSubstitution && options.createsNewApplicationInstance == newInstance && options.activates)
        }
    }

    // MARK: 移走

    @Test func 移走后刷新_别名不指向同名的另一份_记录还在() async throws {
        bench.settings = AppsSettings(aliases: [alias("wx", shared)])
        #expect(try await bench.search("wx").map(\.id) == [shared])
        bench.disk.remove(shared)
        try await bench.bench.run("search.apps.refresh", from: .search)
        #expect(try await bench.search("wx").isEmpty)
        #expect(try await bench.search("流水账").map(\.id) == [AppsBench.personal])
        #expect(bench.settings.aliases == [alias("wx", shared)])
        bench.disk.put(shared, id: "other")   // 原处换成了别的应用，别名也不跟过去
        #expect(try await bench.search("wx").isEmpty)
        bench.disk.put(shared, id: "ledger", modified: .init(timeIntervalSince1970: 2))
        #expect(try await bench.search("wx").map(\.id) == [shared])
    }
    @Test(arguments: ["open", "reveal", "copyPath"]) func 执行时已移走或换成别的_报失效_撤下这一行(_ action: String) async throws {
        for replace in [false, true] {
            let bench = AppsBench(), session = UUID(), answer = try bench.start("流水账", session: session)
            await answer.task?.value
            let item = try #require(answer.items.first)
            bench.disk.remove(item.id)
            if replace { bench.disk.put(item.id, id: "other") }
            await #expect(throws: ActionError.failed(.file, "应用不在原处了")) { try await bench.act(action, on: item) }
            #expect(bench.workspace.calls.isEmpty && bench.fakes.files.revealed.isEmpty && bench.text.written.isEmpty)
            #expect(answer.items.map(\.id) == [AppsBench.personal] && answer.isDone)
        }
    }

    // MARK: 什么时候读目录（A34）

    @Test func 没有应用查询时一次目录也不列() async throws {
        #expect(bench.bench.instance(AppsComponent.self) == nil)
        for text in ["", "  "] { let answer = try bench.start(text); #expect(answer.isDone && answer.items.isEmpty && answer.task == nil) }
        let tagged = AppsBench.Answer()
        _ = try bench.component.search("apps", SearchRequest(session: UUID(), text: "流", tokens: [SearchToken(id: "a", source: "files", title: "", symbol: "", value: "")])) { tagged.batches.append($0) }
        #expect(tagged.isDone && tagged.items.isEmpty)
        bench.settings.folders = ["/Tools"]
        #expect(bench.disk.listed.isEmpty && bench.disk.reads.isEmpty)
    }
    @Test func 一次打开面板只核对一次_下次先给已有结果_只重读变了的() async throws {
        let first = UUID(), second = UUID()
        _ = try await bench.search("l", session: first)
        let round = bench.disk.listed.count, reads = bench.disk.reads.count
        #expect(round == 5 && reads == 3)
        for text in ["ls", "lsz", "流"] { let answer = try bench.start(text, session: first); #expect(answer.task == nil && answer.batches.count == 1 && answer.isDone) }
        #expect(bench.disk.listed.count == round)
        bench.disk.put("/Applications/量时照.app", id: "meter", version: "3.1", modified: .init(timeIntervalSince1970: 9))
        let again = try bench.start("量时照", session: second)
        #expect(again.batches.count == 1 && !again.isDone && again.items[0].accessories == [.text("3.0")])
        await again.task?.value
        #expect(again.isDone && again.items[0].accessories == [.text("3.1")])
        #expect(bench.disk.listed.count == round * 2 && bench.disk.reads.count == reads + 1)
    }
    @Test func 手动刷新全部重读() async throws {
        _ = try await bench.search("l")
        let reads = bench.disk.reads.count
        try await bench.bench.run("search.apps.refresh", from: .search)
        #expect(bench.disk.reads.count == reads * 2)
    }

    // MARK: 迟到的结果

    @Test func 收起面板或停用后到达的读取结果不提交() async throws {
        for disabling in [false, true] {
            let bench = AppsBench(), gate = DispatchSemaphore(value: 0), session = UUID()
            bench.disk.stop.withLock { $0 = gate }
            let answer = try bench.start("流水账", session: session), component = try bench.component
            #expect(await eventually { !bench.disk.listed.isEmpty })
            bench.disk.stop.withLock { $0 = nil }
            if disabling {
                let closing = Task { try await bench.bench.runtime.disable(["search.apps"]) }
                #expect(await eventually { bench.bench.runtime.state(of: "search.apps") == .stopping })
                gate.signal()
                try await closing.value
                #expect(bench.bench.ledger.entries().isEmpty)
            } else {
                component.searchEnded(session)
                gate.signal()
                await answer.task?.value
                #expect(try await bench.search("流水账").count == 2)   // 下次打开从头读
            }
            #expect(answer.batches.isEmpty)
        }
    }
    @Test func 上一次打开面板的收起通知来晚了_不打断这一次() async throws {
        let old = UUID(), new = UUID()
        _ = try await bench.search("流", session: old)
        let answer = try bench.start("量时照", session: new)
        try bench.component.searchEnded(old)
        await answer.task?.value
        #expect(answer.isDone && answer.items.count == 1)
    }
    @Test func 读到一半换词共用同一轮_中途刷新接着等新的一轮() async throws {
        let gate = DispatchSemaphore(value: 0), session = UUID()
        bench.disk.stop.withLock { $0 = gate }
        let first = try bench.start("流", session: session)
        #expect(await eventually { !bench.disk.listed.isEmpty })
        first.task?.cancel()
        let second = try bench.start("量时照", session: session)
        bench.disk.stop.withLock { $0 = nil }
        let refreshed = try bench.component.refresh()
        gate.signal()
        #expect(await refreshed.value == nil)
        await second.task?.value
        #expect(first.batches.isEmpty && second.batches.count == 1 && second.isDone && second.items.count == 1)
        #expect(bench.disk.listed.count == 1 + 5)
    }
    @Test func 读不了目录时照实说_不冒充没有应用() async throws {
        let bare = Bench(plugin: "search", AppsComponent.self)
        let component = try bare.runtime.activate("search.apps").0 as! AppsComponent
        var last: SearchBatch?
        await component.search("apps", SearchRequest(session: UUID(), text: "流")) { last = $0 }?.value
        #expect(last?.isFinal == true && last?.failure == .missing("search.appFolders"))
    }

    // MARK: 应用文件夹

    @Test func 用户加的文件夹排在固定的后面_子文件夹写进位置_同一份只列一次() async throws {
        bench.disk.put("/Work/Tools/流水账.app", id: "ledger")
        bench.disk.put("/Work/Tools/旧版/流水账.app", id: "ledger")
        bench.disk.put("/Work/Tools/链接.app", "流水账", id: "ledger", real: shared)
        #expect(try await bench.search("流水账").count == 2)
        bench.settings.folders = ["/Work/Tools"]
        #expect(try await bench.search("流水账").map(\.subtitle) == ["应用程序", "个人 / 应用程序", "Work / Tools / 旧版", "Work / Tools"])
    }
}

/// 匹配的细则，不经组件。
@Suite struct 应用匹配 {
    private func app(_ name: String, _ place: String = "应用程序") -> InstalledApp {
        InstalledApp(path: "/\(place)/\(name).app", real: "/\(place)/\(name).app", info: AppInfo(bundleID: name, name: name), place: place, keys: [Names.key(name)])
    }
    @Test func 几个词都要命中_取最差的一级_带空格的全名也算相同() {
        let catalog = AppCatalog(apps: [app("Visual Studio Code"), app("Visual Notes")])
        func levels(_ text: String) -> [Int] { catalog.matches(text, aliases: []).map(\.level) }
        #expect(levels("visual studio code") == [0] && levels("visual stu") == [1] && levels("code visual") == [3] && levels("visual") == [1, 1] && levels("visual x").isEmpty)
        #expect(catalog.matches("visual", aliases: []).map(\.app.info.name) == ["Visual Notes", "Visual Studio Code"])   // 短的在前
    }
    @Test func 名称本来就命中同一级时不标别名() {
        let catalog = AppCatalog(apps: [app("Safari")]), alias = AliasRecord(alias: "saf2", path: "/应用程序/Safari.app", name: "Safari", bundleID: "Safari")
        #expect(catalog.matches("saf", aliases: [alias]).map(\.alias) == [nil] && catalog.matches("saf2", aliases: [alias]).map(\.alias) == ["saf2"])
    }
    @Test func 至多给二十行() { #expect(AppCatalog(apps: (0..<50).map { app("甲\($0)") }).matches("甲", aliases: []).count == 20) }
}
