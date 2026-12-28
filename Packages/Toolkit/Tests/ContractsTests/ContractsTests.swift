import Contracts
import CoreGraphics
import Foundation
import ImageIO
import Synchronization
import Testing
import ToolkitTestSupport

private struct CleanupFailure: Error {}

@Suite struct 图像份额 {
    let ledger = Ledger()
    func owner(_ id: ComponentID) -> Owner { Owner(component: id, ledger: ledger) }

    @Test func 最后持有者释放才清理_且只清理一次() throws {
        let cleaned = Mutex(0)
        let shot = try ImageRef(width: 4, height: 4, scale: 2, owner: owner("capture.shot"), cleanup: { cleaned.withLock { $0 += 1 } }) { _ in }
        let pin = try shot.transferred(to: owner("capture.pin")), ocr = try shot.transferred(to: owner("ocr.text"))
        #expect(ledger.entries().count == 1 && ledger.entries()[0].holders.count == 3)   // 共享内容只计一次

        shot.release(); shot.release()                                                     // 重复释放只算一次
        #expect(cleaned.withLock { $0 } == 0)
        #expect(throws: ActionError.stale) { try shot.cgImage() }
        #expect(throws: ActionError.stale) { try shot.transferred(to: owner("late")) }      // 归还后不能再转手
        #expect(try ocr.cgImage().width == 4)
        ocr.release()
        #expect(cleaned.withLock { $0 } == 0 && ledger.entries()[0].holders.map(\.component) == ["capture.pin"])
        pin.release()
        #expect(cleaned.withLock { $0 } == 1 && ledger.entries().isEmpty)
    }

    @Test func 忘记释放时由析构兜底() throws {
        var image: ImageRef? = try ImageRef(copying: TestImage.make(), scale: 1, owner: owner("a"))
        #expect(ledger.entries(of: "a").count == 1)
        _ = image; image = nil
        #expect(ledger.entries().isEmpty)
    }

    @Test func 清理失败时留账_可定位可重试() throws {
        let broken = Mutex(true)
        let image = try ImageRef(width: 1, height: 1, scale: 1, owner: owner("a"),
                                 cleanup: { if broken.withLock({ $0 }) { throw CleanupFailure() } }) { _ in }
        let last = try image.transferred(to: owner("b"))
        image.release(); last.release()
        let entry = try #require(ledger.entries().first)
        #expect(entry.stage == .cleanupFailed && entry.holders.map(\.component) == ["b"])
        #expect(!ledger.retryCleanup(of: "b"))
        broken.withLock { $0 = false }
        #expect(ledger.retryCleanup(of: "b") && ledger.entries().isEmpty)
    }

    @Test func 清理进行中仍算在最后持有者名下() async throws {
        let (entered, enter) = AsyncStream<Void>.makeStream(), go = DispatchSemaphore(value: 0)
        let hold = ledger.hold(label: "临时文件", for: owner("a")) { enter.yield(); go.wait() }
        Thread { hold.release() }.start()
        for await _ in entered { break }
        #expect(ledger.entries(of: "a").map(\.stage) == [.cleaning])
        #expect(ledger.retryCleanup(of: "a") && ledger.entries(of: "a").count == 1)         // 重试不会插队再清一次
        go.signal()
        #expect(await eventually { ledger.entries().isEmpty })
    }

    @Test func 并发转手与释放后账本归零() async throws {
        let image = try ImageRef(copying: TestImage.make(), scale: 1, owner: owner("a"))
        await withTaskGroup(of: Void.self) { group in
            for index in 0..<200 {
                group.addTask { try? image.transferred(to: Owner(component: ComponentID("c\(index % 7)"), ledger: self.ledger)).release() }
            }
        }
        #expect(ledger.entries().first?.holders.count == 1)
        image.release()
        #expect(ledger.entries().isEmpty)
    }

    @Test func 导出只含裁剪后的像素_无源元数据() throws {
        let image = try ImageRef(copying: TestImage.make(), crop: CGRect(x: 5, y: 5, width: 100, height: 20), scale: 2, owner: owner("a"))
        let source = try #require(CGImageSourceCreateWithData(try image.pngData() as CFData, nil))
        let properties = try #require(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any])
        #expect(CGImageSourceGetCount(source) == 1)
        #expect(properties["PixelWidth"] as? Int == 100 && properties["PixelHeight"] as? Int == 20 && properties["DPIWidth"] as? Double == 144)
        #expect(properties["{Exif}"].map { ($0 as? [String: Any])?["UserComment"] == nil } ?? true)
        let decoded = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        #expect(TestImage.pixel(decoded, 4, 4) == [0, 255, 0, 255])     // 左上角的绿块还剩 5×5
        #expect(TestImage.pixel(decoded, 5, 5) == [255, 0, 0, 255])     // 边缘不混色
        #expect(TestImage.pixel(decoded, 95, 0) == [0, 0, 255, 255])
    }
}

@Suite struct 目录 {
    static let host = ComponentManifest(id: .host, title: "宿主", enabledByDefault: true, actions: [ActionDescriptor(id: "host.settings", title: "设置")])
    static func component(_ id: ComponentID, _ actions: ActionID...) -> ComponentManifest {
        ComponentManifest(id: id, title: "\(id)", enabledByDefault: true, actions: actions.map { ActionDescriptor(id: $0, title: "\($0)") })
    }

    @Test func 同名冲突与登记顺序无关() {
        let plugins = [
            PluginManifest(id: "p1", title: "甲", components: [Self.component("p1.a", "dup", "p1.only"), Self.component("same", "p1.same")]),
            PluginManifest(id: "p2", title: "乙", components: [Self.component("p2.a", "dup"), Self.component("same", "p2.same")]),
            PluginManifest(id: "twin", title: "丙", components: [Self.component("t.a", "t.a")]),
            PluginManifest(id: "twin", title: "丁", components: [Self.component("t.b", "t.b")]),
            PluginManifest(id: "old", title: "旧", contract: 0, components: [Self.component("old.a", "old.a")]),
            PluginManifest(id: "bad", title: "冒名", components: [Self.component("bad.a", "host.settings", "bad.ok")]),
        ]
        let reference = Catalog(host: Self.host, plugins: plugins)
        #expect(Set(reference.actions.map(\.id)) == ["host.settings", "p1.only", "bad.ok"])   // 无关动作与宿主动作保留
        #expect(reference.owner(of: "host.settings") == .host)
        #expect(reference.conflicts.count == 5)
        #expect(reference.conflicts.first { $0.id == "dup" }?.sources == ["p1/p1.a", "p2/p2.a"])
        #expect(Set(reference.components.map(\.id)) == ["p1.a", "p2.a", "bad.a"])

        for _ in 0..<50 {
            let shuffled = Catalog(host: Self.host, plugins: plugins.shuffled().map { plugin in
                var plugin = plugin; plugin.components.shuffle(); return plugin
            })
            #expect(shuffled.conflicts == reference.conflicts)
            #expect(shuffled.plugins.map(\.id) == reference.plugins.map(\.id))
            #expect(Set(shuffled.actions.map(\.id)) == Set(reference.actions.map(\.id)))
        }
    }

    @Test func 命令搜索按别名前缀首字母包含排序() {
        func action(_ id: ActionID, _ title: String, _ aliases: String...) -> ActionDescriptor { .init(id: id, title: title, aliases: aliases) }
        let all = [action("a", "全屏截图"), action("b", "区域截图", "截图"), action("c", "截图翻译"), action("d", "钉住", "钉图", "置顶")]
        #expect(CommandSearch.rank(all, query: "截图").map(\.id) == ["b", "c", "a"])
        #expect(CommandSearch.ranked(all, query: "截图").map(\.level) == [0, 1, 3] && CommandSearch.ranked(all, query: "zd").map(\.level) == [2])
        #expect(CommandSearch.ranked(all, query: "").map(\.level) == [0, 0, 0, 0])
        #expect(CommandSearch.rank(all, query: "zd").map(\.id) == ["d"])
        #expect(CommandSearch.rank(all, query: "quyu").map(\.id) == ["b"])
        #expect(CommandSearch.rank(all, query: "").count == 4)
        #expect(CommandSearch.rank(all, query: "录屏").isEmpty)
    }

    @Test func 命令整句搜不到时按空格分词() {
        func action(_ id: ActionID, _ title: String, _ aliases: String...) -> ActionDescriptor { .init(id: id, title: title, aliases: aliases) }
        let all = [action("a", "截图识字", "OCR"), action("b", "区域截图"), action("c", "识字 截图说明")]
        #expect(CommandSearch.rank(all, query: "识字 截图").map(\.id) == ["c"])   // 整句命中就不分词
        #expect(CommandSearch.rank(all, query: "截图 识字").map(\.id) == ["a", "c"])
        #expect(CommandSearch.rank([all[0]], query: "识字　 截图").map(\.id) == ["a"])   // 全角空格、连着几个空格
        #expect(CommandSearch.ranked(all, query: "截图 ocr").map(\.level) == [1])   // 词可以各命中名称与叫法，取最差的一级
        // 功能名命中固定算 3 级：另一个词取前缀 1 级，3 只能来自功能名。
        #expect(CommandSearch.ranked([all[1]], query: "区域 工具", pluginTitle: { _ in "工具箱" }).map(\.level) == [3])
        #expect(CommandSearch.ranked([all[1]], query: "工具箱", pluginTitle: { _ in "工具箱" }).map(\.level) == [3])
        #expect(CommandSearch.rank(all, query: "截图 录屏").isEmpty)
    }

    /// 规格 phrases 决策 14：转写好了再比，与每次现转的逐条一样。
    @Test func 自己拿着转写好的名称_比出来与原来一样() {
        let items = [["全屏截图"], ["区域截图", "截图", "Snip"], ["截图翻译"], ["钉住", "钉图", "置顶"], ["截图识字", "OCR"], ["识字 截图说明"], ["Café Ｍｅｎｕ"], ["  两头空格 "], ["截图"], [""], []]
        // 没有名称的一条，清单里写不出来：用一个什么都碰不上的代替。
        let actions = items.enumerated().map { ActionDescriptor(id: ActionID("\($0)"), title: $1.first ?? "※", aliases: Array($1.dropFirst())) }
        let names = CommandSearch.Prepared(items)
        let queries = ["", "  ", "截图", " 截图 ", "jt", "JTF", "zd", "quyu", "jietu", "t", "ocr", "ＯＣＲ", "cafe", "menu", "两头", "识字 截图", "截图 识字", "识字　 截图", "截图 ocr", "snip 区域", "截图 录屏", "录屏"]
        for query in queries {
            let old = CommandSearch.ranked(actions, query: query), new = CommandSearch.ranked(names, query: query)
            #expect(new.map(\.index) == old.map { Int($0.action.id.rawValue)! } && new.map(\.level) == old.map(\.level), "\(query)")
        }
        // 上面两边都空也算一样，这里钉住几个真有结果的：别名、拼音首字母、分词。
        #expect(CommandSearch.ranked(names, query: "截图").map(\.level) == [0, 0, 1, 1, 3, 3])
        #expect(CommandSearch.ranked(names, query: "zd").map(\.index) == [3] && CommandSearch.ranked(names, query: "zd").map(\.level) == [2])
        #expect(CommandSearch.ranked(names, query: "截图 ocr").map(\.index) == [4] && CommandSearch.ranked(names, query: "录屏").isEmpty)
    }
}

/// 多语言规格第 7 节。真实的名称在应用测试「中英互搜」里查。
@Suite struct 其他语言的名称 {
    private static func action(_ id: ActionID, _ title: String, _ aliases: [String] = [], others: [String] = [], otherAliases: [String] = []) -> ActionDescriptor {
        var action = ActionDescriptor(id: id, title: title, aliases: aliases)
        action.searchNames = SearchNames(title: others, aliases: otherAliases)
        return action
    }
    /// 只有另一种语言的名称时命中的级别，不中为 nil。当前语言的名称取一个什么都碰不上的。
    private static func level(_ name: String, _ query: String) -> Int? { CommandSearch.ranked([action("a", "※", others: [name])], query: query).first?.level }

    @Test(arguments: [("截图", "截图", 0), ("截图翻译", "截图", 1), ("区域截图", "截图", 3), ("从剪贴板钉住", "板", 3), ("截图", "录屏", nil), ("截图", "图截", nil)] as [(String, String, Int?)])
    func 汉字照常比(_ name: String, _ query: String, _ level: Int?) { #expect(Self.level(name, query) == level) }

    @Test(arguments: [("截图翻译", "jt", 2), ("截图翻译", "JTF", 2), ("3 秒后截图", "3m", 2), ("截图翻译", "j", nil), ("区域截图", "jt", nil), ("截图翻译", "jf", nil)] as [(String, String, Int?)])
    func 拼音首字母至少两个_从头开始(_ name: String, _ query: String, _ level: Int?) { #expect(Self.level(name, query) == level) }

    @Test(arguments: [("截图翻译", "jietu", 3), ("截图翻译", "jie", 3), ("安全", "anq", 3), ("安全", "an", nil), ("截图", "ji", nil), ("区域截图", "jietu", nil)] as [(String, String, Int?)])
    func 全拼至少三个_从头开始(_ name: String, _ query: String, _ level: Int?) { #expect(Self.level(name, query) == level) }

    @Test(arguments: [("Record", "record", 0), ("Record Screen", "Re", 1), ("Record Screen", "screen", 3), ("Turn Off Click-Through", "through", 3), ("Turn Off Click-Through", "click through", 3), ("视频转 GIF", "gif", 3), ("Pin from “Files”", "files", 3),
                       ("Record Screen", "r", nil), ("Record Screen", "s", nil), ("Record Screen", "cord", nil), ("Record Screen", "een", nil), ("Record Screen", "rs", nil), ("Record Screen", "recordscreen", nil), ("Settings…", "…", nil)] as [(String, String, Int?)])
    func 英文至少两个字母_从单词开头开始(_ name: String, _ query: String, _ level: Int?) { #expect(Self.level(name, query) == level) }

    @Test func 当前语言的规则不变() {
        for query in ["s", "cord", "een", "rs"] { #expect(CommandSearch.rank([Self.action("a", "Record Screen")], query: query).count == 1, "\(query)") }
        for query in ["j", "jietu", "ji"] { #expect(CommandSearch.rank([Self.action("a", "区域截图", ["截图"])], query: query).count == 1, "\(query)") }
    }

    @Test func 同级里当前语言的在前_不同级仍按级别() {
        let all = [Self.action("甲", "Capture Area", others: ["截图"]), Self.action("乙", "截图"), Self.action("丙", "截图翻译"), Self.action("丁", "Shot", otherAliases: ["截图"]), Self.action("戊", "整屏", others: ["截图机"])]
        let found = CommandSearch.ranked(all, query: "截图")
        #expect(found.map(\.action.id) == ["乙", "甲", "丁", "丙", "戊"] && found.map(\.level) == [0, 0, 0, 1, 1])
        // 两种语言都中时算好的那个；一样好算当前语言的。
        let both = [Self.action("甲", "截图", others: ["Shot"]), Self.action("乙", "拍 shot", others: ["Shot"]), Self.action("丙", "Shot", others: ["Shot"])]
        #expect(CommandSearch.ranked(both, query: "shot").map(\.action.id) == ["丙", "甲", "乙"] && CommandSearch.ranked(both, query: "shot").allSatisfy { $0.level == 0 })
        // 插件名是当前语言的。
        #expect(CommandSearch.ranked([Self.action("甲", "一", others: ["大截图"]), Self.action("乙", "二")], query: "截图") { $0 == "乙" ? "截图" : nil }.map(\.action.id) == ["乙", "甲"])
    }

    @Test func 按空格分词时每个词各认各的语言() {
        let all = [Self.action("甲", "区域截图", others: ["Capture Area"]), Self.action("乙", "录屏", others: ["Record Screen"]), Self.action("丙", "Area 截图")]
        #expect(CommandSearch.ranked(all, query: "area capture").map(\.action.id) == ["甲"])                 // 整句不中，词序也不对
        #expect(CommandSearch.ranked(all, query: "截图 area").map(\.action.id) == ["丙", "甲"])               // 全靠当前语言命中的在前
        #expect(CommandSearch.rank(all, query: "录屏 s").isEmpty && CommandSearch.rank(all, query: "截图 rea").map(\.id) == ["丙"])   // 分开以后照样收紧
    }

    @Test func 其他语言的字不进别名_没写就没有() {
        let action = Self.action("a", "区域截图", ["截图"], others: ["Capture Area"], otherAliases: ["snip"])
        #expect(action.title == "区域截图" && action.aliases == ["截图"] && action.searchNames.title == ["Capture Area"] && action.searchNames.aliases == ["snip"])
        let plain = ActionDescriptor(id: "a", title: "甲"), component = ComponentManifest(id: "a", title: "甲", enabledByDefault: true, actions: []), plugin = PluginManifest(id: "a", title: "甲", components: [])
        for names in [plain.searchNames, component.searchNames, plugin.searchNames] { #expect(names.title.isEmpty && names.aliases.isEmpty) }
        let more = SearchNames(title: ["A"], aliases: ["b"]).adding(aliasesOf: [action.searchNames, plain.searchNames])
        #expect(more.title == ["A"] && more.aliases == ["b", "snip"])
    }
}

@Suite struct 清单默认值 {
    @Test func 不写新字段就与原来一样() {
        #expect(ComponentManifest(id: "a", title: "甲", enabledByDefault: true, actions: []).symbol.isEmpty)      // 空则用插件的图标
        #expect(ActionDescriptor(id: "a.go", title: "执行").placement.group == .other)
        #expect(ActionDescriptor.Placement(.primary, 10) == .init(.primary, 10, .other) && ActionDescriptor.Placement(.primary, 10) != .init(.primary, 10, .markup))
        let shown = ActionDescriptor.fixedKey("a.close", "关闭", in: .pin, KeyCombo(13, .command)), quiet = ActionDescriptor.fixedKey("a.zoom", "放大", in: .pin, KeyCombo(24), isListed: false)
        #expect(shown.isListed && !quiet.isListed)
        #expect(quiet.scope == "pin" && quiet.suggestedKey == KeyCombo(24) && quiet.entries.isEmpty)               // 不列出也照样声明了按键，仍能查冲突
    }
}

@MainActor @Suite struct 订阅 {
    @Test func 结束回调恰好一次_取消与释放都算() {
        var ended = 0
        let first = Subscription { ended += 1 }
        first.cancel(); first.cancel()
        #expect(ended == 1 && !first.isActive)
        var second: Subscription? = Subscription { ended += 1 }
        #expect(second?.isActive == true)
        second = nil
        #expect(ended == 2)
    }

    /// 曾经每读一次「是否有效」就把结束闭包再包一层，调试构建里结束时栈溢出，整个进程崩掉。
    @Test func 收过五万次通知后仍能正常结束() {
        var received = 0, ended = 0
        let signal = ChangeSignal(), token = signal.observe { received += 1 }
        var own: Subscription? = Subscription { ended += 1 }
        for _ in 0..<50_000 { signal.send(); _ = own?.isActive }
        token.cancel(); own = nil
        signal.send()
        #expect(received == 50_000 && ended == 1)
    }
}

@MainActor @Suite struct 迟到结果 {
    @Test func 停用后到达的后台结果不提交() async throws {
        let ledger = Ledger(), old = Owner(component: "a", epoch: 1, ledger: ledger)
        let (gate, open) = AsyncStream<Void>.makeStream()
        var written: [Int] = []
        let work = Task { () -> ActionError? in
            do throws(ActionError) {
                try await old.run("计算", work: { for await _ in gate { break }; return 42 }, commit: { written.append($0) })
                return nil
            } catch { return error }
        }
        #expect(await eventually { ledger.entries(of: "a").map(\.label) == ["计算"] })   // 执行期间账上可见
        old.revoke()                                                                        // 停用
        let new = Owner(component: "a", epoch: 2, ledger: ledger)                           // 又重新启用
        open.yield(); open.finish()
        #expect(await work.value == .disabled("a") && written.isEmpty)
        try await new.run("计算", work: { 7 }, commit: { written.append($0) })
        #expect(written == [7] && ledger.entries().isEmpty)
    }

    @Test func 画布改动后旧结果作废() async {
        let owner = Owner(component: "a", ledger: Ledger()), canvas = ContentSource(), version = canvas.current
        canvas.advance()
        await #expect(throws: ActionError.stale) { try await owner.run("识别", following: version, work: { 1 }, commit: { $0 }) }
        let closed = canvas.current; canvas.close()
        #expect(!closed.isCurrent && !canvas.current.isCurrent)
    }

    @Test func 幕布收起不会恢复用户隐藏的浮窗() {
        let curtain = Curtain(); var hiddenByUser = false
        var visible: Bool { !hiddenByUser && !curtain.isDrawn }
        let lift = curtain.draw(); #expect(!visible)
        hiddenByUser = true; lift(); lift()
        #expect(!visible && !curtain.isDrawn)
    }
}
