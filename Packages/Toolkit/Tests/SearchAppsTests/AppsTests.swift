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

        bench.settings.opens.clear()   // 刚打开过的那一份会排到前面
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
        #expect(actions.map(\.title) == ["打开", "在访达中显示", "固定", "复制路径", "复制名称", "显示包内容", "设置别名…"])
        #expect(actions.map(\.key) == [nil, KeyCombo(36, .command), nil, KeyCombo(8, [.option, .command]), nil, nil, nil])
        #expect(actions.allSatisfy { !$0.startsGroup })
        bench.workspace.live = ["/Applications/量时照.app"]
        let running = try await bench.search("量时照")[0]
        #expect(running.accessories == [.text("3.0"), .symbol("circlebadge.fill", name: "正在运行")])
        let more = running.actions.dropFirst(actions.count)
        #expect(more.map(\.title) == ["隐藏", "退出", "强制退出…"] && more.map(\.startsGroup) == [true, false, false])
        // ⇧⌘Q 是系统的「注销」，没在真机上确认收得到之前不设。
        #expect(more.allSatisfy { $0.key == nil } && more.map(\.isDestructive) == [false, false, true] && more.last?.confirmation == "没保存的内容会丢失。")
        #expect(more.map(\.staysOpen) == [false, true, true])
        let symbols = running.actions.map(\.symbol) + ["circlebadge.fill", "folder.badge.plus"] + AppsComponent.manifest.actions.map(\.symbol) + [AppsComponent.manifest.symbol]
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

    @Test func 英文缩写找得到应用_中文名的用英文名生成() async throws {
        for name in ["Visual Studio Code", "Google Chrome", "Final Cut Pro 11", "GitHub Desktop"] { bench.disk.put("/Applications/\(name).app", id: name) }
        bench.disk.put("/Applications/记账本.app", id: "books", others: ["Money_Book-Helper"])
        for (text, name) in [("vsc", "Visual Studio Code"), ("VSCode", "Visual Studio Code"), ("gc", "Google Chrome"), ("gchrome", "Google Chrome"),
                             ("fcp", "Final Cut Pro 11"), ("fcp11", "Final Cut Pro 11"), ("gd", "GitHub Desktop"), ("ghd", "GitHub Desktop"), ("mbh", "记账本")] {
            let found = try await bench.search(text)
            #expect(found.map(\.title) == [name] && found.map(\.level) == [2], "\(text)")
        }
    }
    @Test func 缩写排在同名与开头相同后面_只认开头_要两个词两个字母() async throws {
        for name in ["Google Chrome", "gcloud", "gc", "Visual Studio Code", "Xcode 15"] { bench.disk.put("/Applications/\(name).app", id: name) }
        let found = try await bench.search("gc")
        #expect(found.map(\.title) == ["gc", "gcloud", "Google Chrome"] && found.map(\.level) == [0, 1, 2])
        #expect(try await bench.search("sc").isEmpty)
        #expect(try await bench.search("x15").isEmpty)
    }

    // MARK: 打错字（规格 search-extras 第 5 节）

    private func install(_ names: String...) { for name in names { bench.disk.put("/Applications/\(name).app", id: name) } }
    /// 猜的那几个的名称。混进正常命中的算错。
    private func guesses(_ text: String) async throws -> [String] {
        let found = try await bench.search(text)
        #expect(found.allSatisfy { $0.isGuess }, "\(text)")
        return found.map(\.title)
    }
    @Test func 打错一两处也猜得到_全名_每个词_全拼与它们的开头() async throws {
        install("WeChat", "Visual Studio Code", "Google Chrome", "Final_Cut-Pro")
        bench.disk.put("/Applications/记账本.app", id: "books", others: ["Moneybook"])
        for (text, name) in [("wecaht", "WeChat"), ("WECAHT", "WeChat"), ("wechqt", "WeChat"), ("wechhat", "WeChat"), ("wecat", "WeChat"),   // 打反、换、多、少
                             ("wehca", "WeChat"), ("visaul studio", "Visual Studio Code"), ("vsiual studoi", "Visual Studio Code"),   // 开头
                             ("stduio", "Visual Studio Code"), ("chrmoe", "Google Chrome"), ("fianl", "Final_Cut-Pro"),   // 每个词
                             ("liangshizhoa", "量时照"), ("liangshzi", "量时照"), ("mnoeybook", "记账本")] {   // 全拼与别的叫法
            #expect(try await guesses(text) == [name], "\(text)")
        }
        #expect(try await guesses("ledegr") == ["流水账"])   // 画板 SearchExtraStates「打错了」
    }
    @Test func 三个字母不猜_四到七个容一处_八个起容两处() async throws {
        install("Maps", "Abcdefgh", "Zoom")
        for text in ["map1", "mpa", "mxp", "zom", "2026", "  "] { #expect(try await bench.search(text).allSatisfy { !$0.isGuess }, "\(text)") }
        #expect(try await guesses("mpas") == ["Maps"])
        #expect(try await guesses("mxxs").isEmpty)
        #expect(try await guesses("xbcdefy").isEmpty)          // 七个字母，两处
        #expect(try await guesses("xbcdefgy") == ["Abcdefgh"])   // 八个字母，两处
        #expect(try await guesses("xbcyefgz").isEmpty)         // 三处
    }
    @Test func 缩写与别名不容错_有正常命中就不猜() async throws {
        install("Visual Studio Code", "Slack", "Slock")
        bench.settings = AppsSettings(aliases: [alias("jizhang", shared)])
        #expect(try await guesses("vscdoe").isEmpty)
        #expect(try await guesses("jizhnag").isEmpty)
        let found = try await bench.search("slack"); #expect(found.map(\.title) == ["Slack"] && !found[0].isGuess)
        #expect(try await guesses("流水帐本子").isEmpty)
    }
    @Test func 至多三个_差得少的在前_再是常打开的() async throws {
        install("Notable", "Notably", "Notabla", "Notabel")
        #expect(try await guesses("notabxe") == ["Notable"])
        bench.settings.opens.add("/Applications/Notably.app", id: "Notably")
        #expect(try await guesses("notabqq").isEmpty)
        #expect(try await guesses("notabl1") == ["Notably", "Notabla", "Notable"])
        install("Notablexy")   // 八个字母，差一处的在差两处、常打开的前面
        #expect(try await guesses("notablxey").first == "Notablexy")
    }
    @Test func 猜的不算条数_照样打得开_没有猜的才给添加应用文件夹() async throws {
        install("WeChat")
        func answer(_ text: String, _ category: SearchCategory?) async throws -> SearchBatch {
            let answer = AppsBench.Answer()
            await (try bench.component.search("apps", SearchRequest(session: UUID(), text: text, category: category)) { answer.batches.append($0) })?.value
            return try #require(answer.batches.last)
        }
        for category in [nil, SearchCategory.apps] {
            let batch = try await answer("wecaht", category)
            #expect(batch.items.map(\.title) == ["WeChat"] && batch.items[0].isGuess && batch.emptyActions.isEmpty && batch.isFinal && batch.counts == [.apps: SearchCount(value: 0, isExact: true)])
        }
        #expect(try await answer("qqqqqq", .apps).emptyActions.count == 1)
        #expect(try await answer("", .apps).items.allSatisfy { !$0.isGuess })
        let row = try #require(try await bench.search("wecaht").first)
        #expect(await row.verify?() == nil); try await bench.act("open", on: row)
        #expect(bench.workspace.calls == [.open("/Applications/WeChat.app", newInstance: false)])
    }
    @Test func 三百个应用猜一次不过5毫秒() async {
        let child = await #expect(processExitsWith: .success, observing: [\.standardOutputContent]) { do { try await 应用搜索().guessesQuickly() } catch { Issue.record("\(error)") } }
        print(String(decoding: child?.standardOutputContent ?? [], as: UTF8.self), terminator: "")
    }
    private func guessesQuickly() async throws {
        let words = ["Visual", "Studio", "Photo", "Music", "Final", "Office", "Remote", "Desktop", "Player", "Editor", "Manager", "Browser"], han = ["微信", "照片", "音乐", "日历", "备忘"]
        for index in 0..<300 {
            let name = index % 3 == 0 ? "\(han[index % 5])\(han[index / 5 % 5])\(index)" : "\(words[index % 12]) \(words[index / 12 % 12]) \(index)"
            bench.disk.put("/Applications/\(name).app", id: name, others: ["\(words[index / 7 % 12]) App \(index)"])
        }
        let catalog = try AppCatalog.read(adding: [], from: bench.disk, reusing: nil)
        #expect(catalog.apps.count >= 300)
        // 字母多的容两处，比得最多；头几个字母与很多应用相同的，走得最远。
        for text in ["visaul stduio", "zhoapian", "ofifce manaegr", "qqqqqqqqqqqqqqqqqqq", "phtoo"] {
            var best = Duration.seconds(9)
            for _ in 0..<5 { let cost = Cost(); _ = catalog.guesses(text); best = min(best, cost.spent) }
            print("\(catalog.apps.count) 个应用，猜「\(text)」一次 \(best)")
            #expect(best <= .milliseconds(5), "\(text) \(best)")
        }
    }

    // MARK: 常用的在前

    @Test func 同一级别里常打开的在前_不越过完全同名的_打开成功才记() async throws {
        for name in ["照", "照片", "照相机大全", "照相机大师"] { bench.disk.put("/Applications/\(name).app", id: name) }
        let plain = ["照", "照片", "照相机大全", "照相机大师", "量时照"]
        let master = try await bench.search("照").first { $0.title == "照相机大师" }!
        #expect(try await bench.search("照").map(\.title) == plain)
        bench.workspace.failure = .failed(.file, "打不开")
        await #expect(throws: ActionError.self) { try await bench.act("open", on: master) }
        for id in ["reveal", "copyPath", "copyName"] { try await bench.act(id, on: master) }
        #expect(bench.settings.opens.isEmpty)
        bench.workspace.failure = nil
        try await bench.act("open", on: master)
        #expect(try await bench.search("照").map(\.title) == ["照", "照相机大师", "照片", "照相机大全", "量时照"])
        // 换成了别的应用，就不算同一个。
        bench.disk.put("/Applications/照相机大师.app", id: "另一个", modified: .init(timeIntervalSince1970: 9))
        #expect(try await bench.search("照").map(\.title) == plain)
    }
    @Test func 记次数不重读应用文件夹_不记输入的字_别名与文件夹不动() async throws {
        bench.settings = AppsSettings(folders: ["/Work/工具"], aliases: [alias("wx", AppsBench.personal)])
        let session = UUID(), item = try await bench.search("wx", session: session)[0], listed = bench.disk.listed.count
        try await bench.act("open", on: item)
        _ = try await bench.search("流水账", session: session)
        #expect(bench.disk.listed.count == listed)
        var read = bench.settings
        let counts = String(decoding: try JSONEncoder().encode(read.openCounts), as: UTF8.self)
        #expect(!counts.contains("wx") && counts.contains("ledger") && read.opens.ranks().recent.map(\.path) == [AppsBench.personal])
        read.opens.clear()
        #expect(read == AppsSettings(folders: ["/Work/工具"], aliases: [alias("wx", AppsBench.personal)]))
    }
    @Test func 过了90天的收起面板时删掉() async throws {
        bench.settings.opens.add(shared, id: "ledger", now: .now - 91 * 86400)
        let session = UUID(); _ = try await bench.search("流水账", session: session)
        try bench.component.searchEnded(session)
        #expect(bench.settings.opens.isEmpty)
    }
    @Test func 旧版存下的别名与应用文件夹都在_记了次数以后也在() throws {
        let old = Data(#"{"aliases":[{"path":"\/Applications\/流水账.app","bundleID":"ledger","alias":"lsz","name":"流水账"},{"alias":"zst","path":"\/Applications\/纸上谈.app","name":"纸上谈"}],"folders":["\/Work\/工具"]}"#.utf8)
        let preferences = MemoryPreferences(old), before = AppsSettings.load(preferences)
        #expect(before.folders == ["/Work/工具"] && before.aliases == [alias("lsz", shared), AliasRecord(alias: "zst", path: "/Applications/纸上谈.app", name: "纸上谈", bundleID: nil)] && before.opens.isOn)
        #expect(preferences.editOpens(of: AppsSettings.self) { $0.add(shared, id: "ledger") } != nil)
        let after = AppsSettings.load(preferences)
        #expect(after.folders == before.folders && after.aliases == before.aliases && !after.opens.isEmpty)
    }

    // MARK: 固定（规格 search-extras 第 2 节）

    @Test func 固定的刚打开就列_不读应用文件夹_照存下的写() async throws {
        let item = try await bench.search("量时照")[0]; try await bench.act("pin", on: item)
        #expect(bench.settings.pins.map(\.path) == [item.id] && bench.settings.pins.map(\.name) == ["量时照"] && bench.settings.pins.map(\.bundleID) == ["meter"])
        let fresh = AppsBench(); fresh.settings = bench.settings; fresh.workspace.live = [item.id]
        let answer = try fresh.start("  "), row = try #require(answer.items.first)
        #expect(answer.isDone && answer.batches.count == 1 && answer.task == nil && fresh.disk.listed.isEmpty && fresh.disk.reads.isEmpty)
        #expect(row.title == "量时照" && row.subtitle == nil && row.accessories.isEmpty && row.pinnedAt != nil && row.icon == .file(URL(filePath: item.id)))
        #expect(row.actions.map(\.title) == ["打开", "在访达中显示", "取消固定", "复制路径", "复制名称", "显示包内容", "设置别名…"])
        #expect(await row.verify?() == nil); try await fresh.act("open", on: row); #expect(fresh.workspace.calls == [.open(item.id, newInstance: false)])
        fresh.disk.remove(item.id); #expect(await row.verify?() == "不在了")
        try await fresh.act("unpin", on: row); #expect(answer.items.isEmpty && fresh.settings.pins.isEmpty)
    }
    /// 「Safari 浏览器」就是这样：应用程序文件夹里的是链接，在跑的那一份在别处。
    @Test func 固定的是链接_已经在跑就不另起() async throws {
        let real = "/Cryptex/浏览.app"
        bench.disk.put("/Applications/浏览.app", id: "browser", real: real); bench.workspace.copies["browser"] = [real]
        try await bench.act("pin", on: try await bench.search("浏览")[0])
        let row = try #require(try bench.start("").items.first); #expect(row.id == "/Applications/浏览.app")
        #expect(await row.verify?() == nil); try await bench.act("open", on: row)
        #expect(bench.workspace.calls == [.open(real, newInstance: false)] && bench.settings.opens.ranks().recent.map(\.path) == [row.id])
        // 在跑的是别处的另一份，仍要另起。
        bench.workspace.copies["browser"] = ["/别处/浏览.app"]; try await bench.act("open", on: row)
        #expect(bench.workspace.calls.last == .open(real, newInstance: true))
    }
    @Test func 查找时固定的在同级最前_画图钉_当场换() async throws {
        for name in ["照", "照片", "照相机大全", "照相机大师"] { bench.disk.put("/Applications/\(name).app", id: name) }
        bench.settings.opens.add("/Applications/照相机大全.app", id: "照相机大全")
        let answer = try bench.start("照"); await answer.task?.value
        try await bench.act("pin", on: try #require(answer.items.first { $0.title == "照相机大师" }))
        #expect(answer.items.map(\.title) == ["照", "照相机大师", "照相机大全", "照片", "量时照"] && answer.isDone)
        #expect(answer.items.map { $0.accessories.contains(.symbol("pin.fill", name: "已固定")) } == [false, true, false, false, false] && answer.items.map { $0.pinnedAt != nil } == [false, true, false, false, false])
    }
    @Test func 满八个不顶掉别的_底栏写先取消一个() async throws {
        bench.settings.pins = (0..<8).map { PinnedApp(path: "/Applications/\($0).app", name: "\($0)") }
        guard case .change(let body)? = try await bench.search("量时照")[0].actions.first(where: { $0.id == "pin" })?.effect else { return #expect(Bool(false)) }
        let outcome = try await body(); #expect(outcome.text == "先取消固定一个" && outcome.keepsRow && bench.settings.pins.count == 8)
    }
    @Test func 固定的缺字段只丢那一条_别名还在() throws {
        let data = Data(#"{"aliases":[{"alias":"zst","path":"/Applications/纸上谈.app","name":"纸上谈"}],"folders":[],"pinnedApps":[{"path":"/甲.app","name":"甲","pinnedAt":5},{"path":"/乙.app","pinnedAt":6},{"path":"/丙.app","name":"丙","bundleID":"c","pinnedAt":7}]}"#.utf8)
        let read = AppsSettings.load(MemoryPreferences(data)); #expect(read.pins.map(\.name) == ["甲", "丙"] && read.aliases.count == 1)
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
    @Test func 复核时已移走或换成别的_说原因_下次不再列() async throws {
        for replace in [false, true] {
            let bench = AppsBench(), session = UUID()
            let item = try await bench.search("流水账", session: session)[0]
            #expect(await item.verify?() == nil && item.dragFile == URL(filePath: item.id))
            bench.disk.remove(item.id)
            if replace { bench.disk.put(item.id, id: "other") }
            #expect(await item.verify?() == "应用不在原处了")
            // 换上来的是另一个应用：重读后照它现在的样子列，不沿用旧的。
            #expect(try await bench.search("流水账", session: session).map(\.id) == (replace ? [shared, AppsBench.personal] : [AppsBench.personal]))
        }
    }

    // MARK: 应用类别与截断

    @Test func 应用类别空输入按名称列全部_全部里仍只要命令() async throws {
        for index in [10, 2] { bench.disk.put("/Applications/工具\(index).app", id: "tool\(index)") }
        let answer = AppsBench.Answer()
        await (try bench.component.search("apps", SearchRequest(session: UUID(), text: "", category: .apps)) { answer.batches.append($0) })?.value
        #expect(answer.items.map(\.title) == ["工具2", "工具10", "量时照", "流水账", "流水账"])
        #expect(answer.batches.last?.counts == [.apps: SearchCount(value: 5, isExact: true)] && answer.batches.last?.emptyActions.isEmpty == true)
        #expect(try await bench.search("").isEmpty)
    }
    /// 一次问几类（规格 search-modes 第 7 节）。
    @Test func 要的几类里没有应用_当场答零条_不读应用文件夹() throws {
        for text in ["", "流水"] {
            var batches: [SearchBatch] = []
            let task = try bench.component.search("apps", SearchRequest(session: UUID(), text: text, scope: [.folders, .files])) { batches.append($0) }
            #expect(task == nil && batches.count == 1 && batches[0].isFinal && batches[0].items.isEmpty && batches[0].emptyActions.isEmpty && bench.disk.listed.isEmpty, "「\(text)」")
        }
    }
    @Test func 要的几类里有应用_空输入列全部_没有结果时给添加应用文件夹() async throws {
        func answer(_ text: String) async throws -> SearchBatch? {
            let answer = AppsBench.Answer()
            await (try bench.component.search("apps", SearchRequest(session: UUID(), text: text, scope: [.apps, .files])) { answer.batches.append($0) })?.value
            return answer.batches.last
        }
        #expect(try await answer("")?.items.map(\.title) == ["量时照", "流水账", "流水账"])
        #expect(try await answer("qqqqqq")?.emptyActions.map(\.id) == ["addAppFolder"])
    }
    @Test func 超过20个也全给_面板才展得开() async throws {
        for index in 0..<25 { bench.disk.put("/Applications/设置\(index).app", id: "s\(index)") }
        for category in [nil, SearchCategory.apps] {
            let answer = AppsBench.Answer()
            await (try bench.component.search("apps", SearchRequest(session: UUID(), text: "设置", category: category)) { answer.batches.append($0) })?.value
            let last = try #require(answer.batches.last)
            #expect(last.items.count == 25 && last.unlisted.isEmpty && last.counts == [.apps: SearchCount(value: 25, isExact: true)])
        }
    }
    @Test func 应用类别没有结果时给添加应用文件夹_选了就搜得到_取消不出声() async throws {
        let answer = AppsBench.Answer()
        await (try bench.component.search("apps", SearchRequest(session: UUID(), text: "记账", category: .apps)) { answer.batches.append($0) })?.value
        let add = try #require(answer.batches.last?.emptyActions.first)
        #expect(add.title == "添加应用文件夹…" && add.staysOpen && add.opensWindow && answer.batches.last?.emptyActions.count == 1)
        #expect(try await bench.search("记账").isEmpty)
        guard case .run(let run) = add.effect else { Issue.record("不是执行"); return }
                await #expect(throws: ActionError.cancelled) { try await run() }
        bench.disk.put("/Tools/记账.app", id: "books")
        bench.fakes.files.onPick = { _ in URL(filePath: "/Tools") }
        try await run()
        #expect(bench.settings.folders == ["/Tools"])
        #expect(try await bench.search("记账").map(\.title) == ["记账"])
    }

    // MARK: 运行中的应用

    @Test func 只作用于所选路径那一份() async throws {
        bench.workspace.live = [shared, AppsBench.personal]
        let mine = try await bench.search("流水账")[1]
        #expect(mine.id == AppsBench.personal)
        try await bench.act("hide", on: mine)
        try await bench.act("quit", on: mine)
        #expect(bench.workspace.calls == [.hide(AppsBench.personal), .quit(AppsBench.personal, force: false)] && bench.workspace.live == [shared])
    }
    @Test func 退出后等它真的退出才撤圆点_在问要不要保存不算失败() async throws {
        bench.workspace.live = [shared]
        let answer = try bench.start("流水账")
        await answer.task?.value
        try bench.component.quitChecks = 2
        bench.workspace.isAsking = true
        try await bench.act("quit", on: answer.items[0])
        #expect(answer.items[0].accessories.contains(.symbol("circlebadge.fill", name: "正在运行")))
        bench.workspace.isAsking = false
        try await bench.act("forceQuit", on: answer.items[0])
        #expect(bench.workspace.calls.last == .quit(shared, force: true))
        #expect(await eventually { answer.items[0].accessories == [.text("2.4.1")] })
        #expect(answer.items[0].actions.allSatisfy { $0.id != "quit" })
    }
    @Test func 退出的动作不陪着等_后来退了才撤圆点() async throws {
        bench.workspace.live = [shared]; bench.workspace.isAsking = true
        let answer = try bench.start("流水账")
        await answer.task?.value
        try bench.component.quitChecks = 100
        let batches = answer.batches.count
        try await bench.act("quit", on: answer.items[0])
        #expect(answer.batches.count == batches)
        bench.workspace.live = []
        #expect(await eventually { answer.items[0].accessories == [.text("2.4.1")] })
    }
    @Test func 收起面板或停用后不再盯着退出() async throws {
        for disabling in [false, true] {
            let bench = AppsBench(), session = UUID()
            bench.workspace.live = [shared]; bench.workspace.isAsking = true
            let answer = try bench.start("流水账", session: session)
            await answer.task?.value
            let component = try bench.component, batches = answer.batches.count
            component.quitChecks = 100
            try await bench.act("quit", on: answer.items[0])
            if disabling { try await bench.bench.runtime.disable(["search.apps"]) } else { component.searchEnded(session) }
            bench.workspace.live = []
            try await Task.sleep(for: .milliseconds(300))
            #expect(answer.batches.count == batches)
        }
    }
    @Test func 系统不接受请求时照实说_已经自己退了不算() async throws {
        bench.workspace.live = [shared]
        let item = try await bench.search("流水账")[0]
        bench.workspace.refuses = true
        for action in ["hide", "quit", "forceQuit"] { await #expect(throws: ActionError.failed(.file, "系统没有接受")) { try await bench.act(action, on: item) } }
        bench.workspace.live = []
        try await bench.act("quit", on: item)
    }
    @Test func 访达与本应用不给隐藏和退出_圆点照画() async throws {
        let finder = "/System/Library/CoreServices/Finder.app"
        bench.disk.put(finder, "访达", id: "com.apple.finder")
        try bench.component.ownID = "meter"
        bench.workspace.live = [finder, "/Applications/量时照.app"]
        for text in ["访达", "量时照"] {
            let item = try await bench.search(text)[0]
            #expect(item.accessories.contains(.symbol("circlebadge.fill", name: "正在运行")))
            #expect(!item.actions.contains { ["hide", "quit", "forceQuit"].contains($0.id) })
        }
    }
    @Test func 复制名称_显示包内容_简介默认不列() async throws {
        let item = try await bench.search("量时照")[0]
        try await bench.act("copyName", on: item)
        try await bench.act("contents", on: item)
        #expect(bench.text.written == ["量时照"] && bench.fakes.files.revealed == [[URL(filePath: "/Applications/量时照.app/Contents")]])
        #expect(!AppsComponent.hasTriedInfo && !item.actions.contains { $0.id == "info" })
    }

    @Test func 没有Contents的包定位到里面实际在的一项_空包说没有打开() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "apps-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let disk = SystemAppFolders()
        for (name, items, shown) in [("常规", ["Contents", "Wrapper"], "Contents"), ("手机", ["Wrapper", "WrappedBundle"], "WrappedBundle"), ("平铺", [".隐藏", "Info.plist"], "Info.plist")] {
            let app = folder.appending(path: "\(name).app")
            for item in items { try FileManager.default.createDirectory(at: app.appending(path: item), withIntermediateDirectories: true) }
            #expect(disk.contents(app.path) == "\(app.path)/\(shown)")
        }
        #expect(disk.contents(folder.appending(path: "没有.app").path) == nil)
        let item = try await bench.search("量时照")[0]
        bench.disk.remove("/Applications/量时照.app")
        await #expect(throws: ActionError.failed(.file, "应用里没有可显示的内容")) { try await bench.act("contents", on: item) }
        #expect(bench.fakes.files.revealed.isEmpty)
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
    @Test func 匹配全给_列几个由来源定() { #expect(AppCatalog(apps: (0..<50).map { app("甲\($0)") }).matches("甲", aliases: []).count == 50) }
}
