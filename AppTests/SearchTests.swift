import AppKit
import CommandRouting
import Contracts
@testable import Popdo
import SwiftUI
import Testing

@MainActor @Suite struct 搜索规则 {
    let a = ManualSource("a"), b = ManualSource("b")
    func model() -> SearchModel { let model = SearchModel(center: CommandRouter.stub(), sources: [a, b]); model.open(); return model }
    func ids(_ model: SearchModel) -> [String] { model.rows.map { "\($0.id.source).\($0.id.item)" } }

    @Test func 只接受最新一次查询的结果() {
        let model = model()
        model.type("旧"); model.type("新")
        a.update[2](.finished([item("新")]))
        a.update[1](.finished([item("旧")]))                              // 乱序：旧查询后到
        a.update[0](.failed(.stale))
        #expect(ids(model) == ["a.新"] && model.query == "新" && model.strips.isEmpty)
        model.close()
        b.update[2](.finished([item("迟到")]))                            // 收起后到达
        #expect(model.rows.isEmpty && model.selection == nil && model.pending == nil)
    }

    @Test func 不同来源可以重名_同一来源重复只留一条() {
        let model = model()
        a.update[0](.finished([item("1"), item("1")])); b.update[0](.finished([item("1")]))
        #expect(ids(model) == ["a.1", "b.1"])
    }

    @Test func 迟到的结果不改变回车目标() {
        let model = model()
        b.update[0](.finished([item("1"), item("2")]))
        #expect(model.selection == .init(source: "b", item: "1"))
        model.move(1)
        a.update[0](.partial([item("x")])); a.update[0](.finished([item("x"), item("y")]))   // 排在前面的来源后到
        #expect(ids(model) == ["a.x", "a.y", "b.1", "b.2"] && model.selection == .init(source: "b", item: "2"))
    }

    @Test func 选中对象失效后禁用执行_不换成同一行的新对象() {
        let model = model()
        b.update[0](.finished([])); a.update[0](.finished([item("1"), item("2"), item("3")]))
        model.move(1)
        model.refresh()
        #expect(ids(model) == ["a.1", "a.2", "a.3"] && model.pending != nil)     // 刷新期间先保留
        a.update[1](.finished([item("1"), item("新"), item("3")]))
        #expect(ids(model) == ["a.1", "a.2", "a.新", "a.3"] && model.selected?.unavailable != nil && model.pending == nil)
        model.toggleActions(); #expect(model.actionIndex == nil)
        model.move(1)                                                     // 主动移开后才不再保留
        #expect(ids(model) == ["a.1", "a.新", "a.3"] && model.selection?.item == "新" && model.pending != nil)
    }

    @Test func 单一来源失败不清空其他来源_也不说没有匹配() {
        let model = model()
        model.type("词")
        a.update[1](.finished([item("1")])); b.update[1](.partial([item("2")])); b.update[1](.failed(.failed(.internalError, "磁盘未连接")))
        #expect(ids(model) == ["a.1", "b.2"] && model.strips.map(\.source.title) == ["b"] && !model.isLoading)
        model.type("无")
        a.update[2](.finished([])); #expect(!model.isEmptyResult && model.isLoading)
        b.update[2](.failed(.stale)); #expect(!model.isEmptyResult)       // 有来源没查成，不能断言没有
        model.type("空")
        a.update[3](.finished([])); b.update[3](.finished([])); #expect(model.isEmptyResult)
    }

    @Test func 动作层先返回上一层() {
        let model = model()
        a.update[0](.finished([item("1"), item("2")]))
        model.toggleActions(); model.move(1); model.move(5)
        #expect(model.actionIndex == 1 && model.pending?.title == "拷贝路径" && model.selection?.item == "1")
        #expect(model.back() && model.pending?.title == "打开" && !model.back())
        model.toggleActions(); model.type("改词"); #expect(model.actionIndex == nil)
    }

    @Test func 展开动作层后刷新_按标识找回动作_没有了就禁用执行() {
        func only(_ ids: String...) -> SearchResult {
            var item = item("1"); item.actions = ids.map { .init(id: $0, title: $0, symbol: "doc", run: {}) }
            return item
        }
        let model = model()
        a.update[0](.finished([only("open", "copy", "show")]))
        model.toggleActions(); model.move(1)
        model.refresh(); a.update[1](.finished([only("copy", "open")]))   // 换了次序，回车仍是原来那个
        #expect(model.actionIndex == 0 && model.pending?.id == "copy")
        model.refresh(); a.update[2](.finished([only("open")]))           // 没有了：不越界，也不改成执行默认动作
        #expect(model.isActionsOpen && model.actionIndex == nil && model.pending == nil && model.unavailable != nil)
        model.move(1); #expect(model.pending?.id == "open" && model.unavailable == nil)

        model.refresh(); a.update[3](.finished([only("open", "copy", "show")])); model.move(1)
        model.refresh(); a.update[4](.finished([only("open", "show")]))
        model.move(1); #expect(model.pending?.id == "show")               // 从原位继续，不跳过顶上来的动作
        model.refresh(); a.update[5](.partial([])); #expect(model.pending == nil)
        a.update[5](.finished([only("open", "show")])); #expect(model.pending?.id == "show")   // 对象回来后不落到默认动作
        #expect(model.back() && model.pending?.id == "open")
    }

    @Test func 换词_刷新_收起都取消旧查询() {
        let model = model()
        model.type("词"); #expect(a.tasks.map(\.isCancelled) == [true, false] && b.tasks.map(\.isCancelled) == [true, false])
        model.refresh(); #expect(a.tasks.map(\.isCancelled) == [true, true, false])
        model.close(); #expect((a.tasks + b.tasks).allSatisfy { $0.isCancelled })
    }

    // MARK: 只用键盘走到按钮（HST-07）

    private func act(_ id: String, _ effect: SearchResult.Action.Effect = .run {}) -> SearchResult.Action { .init(id: id, title: id, symbol: "doc", staysOpen: true, effect: effect) }
    /// 首次选目录的卡。
    private func card() -> SearchNotice {
        SearchNotice(id: "卡", text: "选几个文件夹", button: act("开始"), options: [SearchControl(id: "桌面", title: "桌面", isOn: true) {}, SearchControl(id: "文稿", title: "文稿", isOn: true) {}], moreButtons: [act("不用"), act("选其他…")])
    }
    private func batch(_ ids: [String], isFinal: Bool = true, notices: [SearchNotice] = []) -> SearchBatch { SearchBatch(items: ids.map { item($0) }, isFinal: isFinal, notices: notices) }
    private func at(_ model: SearchModel) -> String? {
        switch model.stops.first(where: { $0 == model.focus && model.isFocusChosen || $0 == model.selection.map(SearchModel.Stop.row) }) { case .row(let id): id.item; case .option(_, let id), .button(_, let id): id; case nil: nil }
    }

    @Test func 上下键照画面次序走过行_提示条与卡里的每一处_到头不动() {
        let model = model(); model.type("字")   // 没写字时卡在最上面
        a.update[1](batch(["1", "2"], notices: [SearchNotice(id: "没有按钮", text: "还没扫完"), SearchNotice(id: "条", text: "查不了", button: act("搜索范围…")), card()])); b.update[1](.failed(.stale))
        #expect(at(model) == "1" && model.focus == nil)                                          // 有结果时默认还是第一条
        var seen: [String?] = []; for _ in 0..<9 { model.move(1); seen.append(at(model)) }
        #expect(seen == ["2", "搜索范围…", "桌面", "文稿", "选其他…", "不用", "开始", "", ""])           // 最后是失败那一条的「重试」
        #expect(model.focus == .button("b", "") && model.selected == nil && model.pending == nil && !model.hasMoreActions && !model.enter())
        for _ in 0..<7 { model.move(-1) }; #expect(at(model) == "2" && model.focus == nil && model.pending != nil)
        model.move(1); model.type("词"); a.update[2](batch(["1"], notices: [card()])); b.update[2](.finished([])); #expect(at(model) == "1")   // 换了词从头选
    }
    @Test func 没有能执行的行时回车归第一个按钮_还在查时不算_有结果就不归它() {
        let model = model()
        model.type("词"); a.update[1](batch([], notices: [SearchNotice(id: "没有按钮", text: "还没扫完"), card()])); #expect(model.focus == nil)   // 应用随后就到，不能先按下「开始」
        b.update[1](.finished([])); #expect(model.focus == .button("a/卡", "开始") && !model.isFocusChosen)
        model.move(-1); #expect(model.focus == .button("a/卡", "不用") && model.isFocusChosen)
        var off = item("1"); off.unavailable = "没有开启"
        model.type("词二"); a.update[2](SearchBatch(items: [off], isFinal: true, notices: [card()])); b.update[2](.finished([]))
        #expect(model.selection?.item == "1" && model.unavailable == "没有开启" && model.focus == .button("a/卡", "开始"))
        model.move(1); #expect(model.focus == .option("a/卡", "桌面"))                              // 从选中的那行接着走
        model.type("词三"); a.update[3](batch(["1"], notices: [card()])); b.update[3](.finished([])); #expect(model.selection?.item == "1" && model.focus == nil)
        model.reject(model.rows[0].id, "文件不在了"); #expect(model.focus == nil && model.unavailable == "文件不在了")   // 选好的才失效：回车不落到按钮上
        model.type("词四"); a.update[4](batch(["1"], notices: [card()])); b.update[4](.finished([])); a.update[4](SearchBatch(items: [off], isFinal: true, notices: [card()]))
        #expect(model.selection?.item == "1" && model.unavailable == "没有开启" && model.focus == nil)   // 来源自己改口的也一样
    }
    @Test func 停在按钮上_晚到的结果不抢_撤下了回车不落到别处_按过的才从头选() {
        let model = model(); var ran: [String] = []
        func press() -> Bool { model.focus.map { model.press($0) { ran.append($0.id) } } ?? false }
        model.type("词"); a.update[1](batch([], isFinal: false, notices: [card()])); model.move(1); model.move(1); #expect(at(model) == "文稿")
        b.update[1](.finished([item("1"), item("2")])); a.update[1](batch(["3"], notices: [card()])); #expect(at(model) == "文稿" && model.selection == nil && model.unavailable == nil)
        model.move(1); #expect(at(model) == "选其他…"); a.update[1](batch(["3"]))
        #expect(!press() && ran.isEmpty && model.selection == nil && model.unavailable == "这个动作已失效，请重新选择")
        a.update[1](batch(["3"], notices: [card()])); #expect(model.unavailable == nil && press() && ran == ["选其他…"])   // 又回来了还是它
        a.update[1](batch(["3"], isFinal: false)); #expect(model.selection == nil && model.unavailable == nil)             // 按过了：查完再定
        a.update[1](batch(["3"])); #expect(model.selection?.item == "3" && !model.isFocusChosen)
        model.move(-1); model.move(-1); #expect(model.selection?.item == "3")
        // 重试又失败的还停在它上面。
        a.update[1](.failed(.stale)); for _ in 0..<4 { model.move(1) }; #expect(model.focus == .button("a", "") && press() && a.asked == ["", "词", "词"])
        a.update[2](.failed(.stale)); #expect(model.focus == .button("a", "") && model.isFocusChosen)
        a.update[2](batch(["3"])); #expect(!press() && model.selection == nil && model.unavailable == "这个动作已失效，请重新选择")   // 又失败过，之后自己好的不算按出来的
    }
    @Test func 按过的按钮撤下_还在查时从头走_不落到中间某一行() {
        let model = model(), many = (1...8).map(String.init)
        for (step, wanted) in [(1, "1"), (-1, "8")] {
            model.type("词\(step)"); b.update.last!(.finished([])); a.update.last!(batch([], notices: [card()])); model.move(-1); model.move(1); #expect(at(model) == "开始")
            #expect(model.press(model.focus!) { _ in }); a.update.last!(batch(many, isFinal: false)); #expect(model.selection == nil && model.unavailable == nil)
            model.move(step); #expect(model.selection?.item == wanted)
        }
    }
    @Test func 按过的按钮还在_没做成或答完以后就和没按过一样() {
        let model = model()
        /// 停在「选其他…」按下。
        func press() { model.type(model.query + "词"); b.update.last!(.finished([])); a.update.last!(batch(["1"], notices: [card()])); for _ in 0..<3 { model.move(1) }; #expect(at(model) == "选其他…" && model.press(model.focus!) { _ in }) }
        func isLost() -> Bool { b.update.last!(.finished([])); a.update.last!(batch(["1", "2"])); return model.selection == nil && model.unavailable == "这个动作已失效，请重新选择" }
        press(); model.settle(isFailed: true); #expect(at(model) == "选其他…" && isLost())                                // 选文件夹时取消了，卡过后自己撤下
        press(); model.settle(); a.update.last!(batch(["1"], notices: [card()])); #expect(at(model) == "选其他…" && isLost())   // 加了一个，卡还在
        press(); model.settle(); a.update.last!(batch(["1"], isFinal: false, notices: [card()])); #expect(!isLost() && model.selection?.item == "1")   // 答到一半还带着卡
        press(); a.update.last!(batch(["1"], notices: [card()])); model.settle(); #expect(!isLost() && model.selection?.item == "1")                     // 做完以前答的不算
    }
    @Test func 没有结果时的按钮也走得到_没有给按钮的是清除输入() {
        let model = model(); var ran: [String] = []
        model.type("词"); a.update[1](SearchBatch(items: [], isFinal: true, emptyActions: [act("清除筛选"), act("换个目录…")])); b.update[1](.finished([]))
        #expect(model.stops == [.button(nil, "清除筛选"), .button(nil, "换个目录…")] && model.focus == model.stops[0] && !model.isFocusChosen)
        model.move(1); #expect(model.press(model.focus!) { ran.append($0.id) } && ran == ["换个目录…"])
        model.type("词二"); a.update[2](.finished([])); b.update[2](.finished([])); #expect(model.press(model.focus!) { _ in } && model.query == "")
        a.update[3](.finished([])); b.update[3](.finished([])); #expect(model.stops.isEmpty && model.focus == nil); model.move(1)
    }

    // MARK: 换个目录

    private func token(_ value: String, trail: [SearchToken]? = nil, isFilter: Bool = false) -> SearchToken { SearchToken(id: UUID().uuidString, source: "a", title: value, symbol: "folder", value: value, trail: trail, isFilter: isFilter) }

    @Test func 换个目录之后_Esc与叉都放回原来的字_标签与模式_再按就没有可退的() {
        let a = ManualSource("a", understandsTokens: true, categories: [.files, .folders]), model = SearchModel(center: CommandRouter.stub(), sources: [a])
        let filter = token("ext:pdf", isFilter: true), pick = token("pick:报价")
        for way in ["Esc", "叉", "先筛选", "选好文件夹"] {
            model.open(); model.choose(.files); model.type("报"); model.rewrite("报价", [filter]); model.choose(.files); #expect(!model.leave())
            model.rewrite("", [pick, filter]); #expect(model.mode == .folders && model.query == "")   // 排在最前、列文件或文件夹的模式
            switch way {
            case "叉": model.remove(filter); model.type("合"); model.remove(model.tokens[0])               // 去掉别的标签只是去掉
            case "先筛选": model.type("合"); #expect(model.leave())
            case "选好文件夹": model.rewrite("报价", [token("at:/合同", trail: []), filter]); #expect(model.place != nil && model.leave())
            default: #expect(model.leave())
            }
            #expect(model.query == "报价" && model.tokens == [filter] && model.mode == .files && a.requests.last?.scope == [.files] && !model.leave(), "\(way)"); model.close()
        }
        // 自己去掉了标签、清空了，就没有原处可回。
        model.open(); model.type("报价"); model.rewrite("", [pick]); #expect(model.removeLastToken() && model.query == "" && !model.leave())
    }
    @Test func 在文件夹里换个目录_先回到那个文件夹_再回到最初_选好了别处就一次回到最初() {
        let a = ManualSource("a", understandsTokens: true), model = SearchModel(center: CommandRouter.stub(), sources: [a])
        let here = token("at:/合同", trail: []), pick = token("pick:报价"); defer { model.close() }
        model.open(); model.type("合"); model.rewrite("", [here]); model.type("报价"); model.rewrite("", [pick]); #expect(model.place == nil)
        #expect(model.leave() && model.tokens == [here] && model.query == "报价" && model.leave() && model.tokens.isEmpty && model.query == "合" && !model.leave())
        model.rewrite("", [here]); model.rewrite("", [pick]); model.rewrite("报价", [token("at:/别处", trail: [])]); model.rewrite("", [pick]); #expect(model.leave() && model.place?.value == "at:/别处")
        #expect(model.leave() && model.tokens.isEmpty && model.query == "合" && !model.leave())
    }

    // MARK: 筛选

    @Test func 只加_换_去掉筛选的改写留在原模式_没有可退的一层_连文件夹线索一起去掉才换过去() {
        let a = ManualSource("a", understandsTokens: true, categories: [.files, .folders]), model = SearchModel(center: CommandRouter.stub(), sources: [a]); defer { model.close() }
        let picture = token("kind:image", isFilter: true), movie = token("kind:movie", isFilter: true), folder = token("dir:合同")
        model.open(); model.choose(.files); model.type("报价 -草稿")
        // 选、换、去掉，再选上以后「清除筛选」：排除词也清掉，文字因此变了，仍算只去掉了筛选。
        for (text, tokens) in [("报价 -草稿", [picture]), ("报价 -草稿", [movie]), ("报价 -草稿", []), ("报价 -草稿", [picture]), ("报价", [])] {
            model.rewrite(text, tokens); #expect(model.mode == .files && a.requests.last?.scope == [.files] && model.query == text && model.tokens == tokens)
        }
        #expect(!model.leave())
        model.rewrite("报价", [folder, picture]); #expect(model.mode == .folders); model.choose(.files)            // 加了文件夹线索，照旧
        model.rewrite("报价", [folder, movie]); #expect(model.mode == .files)
        model.rewrite("报价", []); #expect(model.mode == .folders && !model.leave())
        // 在文件夹里选的，Esc 仍一次回到进来以前，不停在选筛选之前。
        let here = token("at:/合同", trail: []); model.rewrite("", [here])
        model.rewrite("", [here, picture]); #expect(model.mode == .folders && model.place == here && model.tokens == [here, picture])
        #expect(model.leave() && model.query == "报价" && model.tokens.isEmpty && !model.leave())
    }
    /// 带「筛选」的一批：种类里两项，外加一个开关。
    private func filter(isOn: Bool = false, ran: @escaping @MainActor @Sendable (String) -> Void = { _ in }) -> SearchControl {
        SearchControl(id: "filter", title: "筛选", isOn: false, toggle: { ran("不该切换") }, symbol: "line.3.horizontal.decrease") {
            func pick(_ id: String, _ title: String, isOn: Bool = false) -> SearchResult.Action { .init(id: id, title: title, symbol: "", effect: .rewrite(text: "", tokens: [SearchToken(id: id, source: "文件", title: title, symbol: "", value: id, isFilter: true)]), isOn: isOn) }
            return [.init(id: "kind", title: "种类", symbol: "", effect: .submenu { [pick("kind:image", "图片", isOn: true), pick("kind:movie", "影片")] }),
                    .init(id: "contents", title: "正文", symbol: "", startsGroup: true, staysOpen: true, effect: .run { ran("正文") }, isOn: isOn)]
        }
    }
    @Test func 筛选与选中哪一行无关_没有结果_选中的失效了也用得了() async {
        let (model, source) = files()
        #expect(!model.toggleMenu())                                                                   // 没有按钮
        source.update.last!(SearchBatch(items: [], isFinal: false, controls: [filter()]))
        #expect(model.isWaiting && model.toggleMenu() && model.pending?.id == "kind" && model.unavailable == nil)   // 还在查
        var gone = item("1"); gone.unavailable = "文件不在了"
        source.update.last!(SearchBatch(items: [gone], isFinal: true, controls: [filter()])); #expect(model.isActionsOpen && model.unavailable == nil && model.pending?.id == "kind")
        model.type("没有的"); #expect(!model.isActionsOpen)
        source.update.last!(SearchBatch(items: [], isFinal: true, controls: [filter()], emptyActions: [.init(id: "clear", title: "清除筛选", symbol: "xmark") {}]))
        #expect(model.isEmptyResult && model.focus == .button(nil, "clear") && model.toggleMenu() && model.focus == nil && model.pending?.id == "kind")              // 回车归「筛选」，不归「清除筛选」
        model.move(1); #expect(model.pending?.id == "contents" && model.actionIndex == 1)
        source.update.last!(SearchBatch(items: [], isFinal: true, controls: [filter(isOn: true)])); #expect(model.pending?.isOn == true)   // 新的一批来了跟着换
        source.update.last!(SearchBatch(items: [], isFinal: true)); #expect(!model.isActionsOpen)      // 按钮撤了就收起
    }
    @Test func 筛选与更多动作互相换_写到一半的名称不丢() {
        let (model, source) = files(), row = item("1")
        source.update.last!(SearchBatch(items: [row], isFinal: true, controls: [filter()]))
        model.toggleActions(); #expect(model.openControl == nil && model.actions.map(\.id) == row.actions.map(\.id))
        model.toggleMenu(); #expect(model.openControl?.id == "filter" && model.actions.map(\.id) == ["kind", "contents"])
        model.toggleActions(); #expect(model.openControl == nil && model.isActionsOpen && model.back() && !model.isActionsOpen)
        model.toggleMenu(); model.toggleMenu(); #expect(!model.isActionsOpen)
        model.edit(SearchEdit(text: "报价.md") { _ async throws(ActionError) in throw .cancelled }, row.actions[0]); model.write("报价单.md")
        #expect(model.toggleMenu() && model.page?.text == "报价单.md" && model.openControl == nil)
    }
    @Test func 筛选从按钮下面展开_结果再少也放得下_勾与念法() async throws {
        let (model, source) = files(); var ran: [String] = []
        source.update.last!(SearchBatch(items: [], isFinal: true, controls: [SearchControl(id: "contents", title: "正文", isOn: true) {}, filter { ran.append($0) }]))
        let before = SearchLayout.height(of: model), closed = try #require(shown(model).labeled("筛选"))
        #expect(closed.frame.maxX == SearchLayout.width - 20 && closed.frame.height == 26 && closed.value as? String == "已收起")
        closed.press(); let height = SearchLayout.height(of: model)
        #expect(model.openControl != nil && height == max(before, 52 + 79 + 8))
        #expect(SearchLayout.layerFrame(of: model) == CGRect(x: 424, y: height - 52 - 79, width: 236, height: 79))
        var list = shown(model)
        #expect(list.labeled("筛选")?.value as? String == "已展开" && list.labeled("种类")?.frame == CGRect(x: 430, y: 58, width: 224, height: 28) && list.labeled("种类")?.isSelected == true)
        guard case .submenu(let load)? = model.pending?.effect else { Issue.record("没有下一层"); return }
        model.expand(model.pending!, load)
        #expect(await eventually { model.page?.title == "种类" })
        list = shown(model)
        #expect(list.labeled("返回") != nil && list.labeled("图片")?.value as? String == "已勾选" && (list.labeled("影片")?.value as? String ?? "") == "" && list.labeled("影片")?.frame.minY == 52 + 6 + 28 * 2)
        #expect(model.back() && model.openControl != nil && model.actionIndex == 0 && model.back() && !model.isActionsOpen && ran.isEmpty)
    }

    @Test func 筛选里打字挑_面板不跟着缩() async throws {
        let (model, source) = files(), kinds = ["图片", "影片", "音频", "文稿", "压缩包", "代码"].map { SearchResult.Action(id: $0, title: $0, symbol: "") {} }
        source.update.last!(SearchBatch(items: [], isFinal: true, controls: [SearchControl(id: "filter", title: "筛选", isOn: false, toggle: {}) { [.init(id: "kind", title: "种类", symbol: "", effect: .submenu { kinds })] }]))
        model.toggleMenu(); model.expand(model.pending!) { () async throws(ActionError) in kinds }
        #expect(await eventually { model.page?.title == "种类" })
        let height = SearchLayout.height(of: model); #expect(height == CGFloat(268))
        for text in ["影", "没有的", ""] { model.write(text); #expect(SearchLayout.height(of: model) == height, "\(text)") }
    }
    @Test func 浏览时标签与开关再多_筛选仍贴着右边_放大镜与打字的地方都在() throws {
        func filter(_ title: String) -> SearchToken { SearchToken(id: title, source: "文件", title: title, symbol: "", value: title, isFilter: true) }
        func toggle(_ title: String, _ isOn: Bool) -> SearchControl { SearchControl(id: title, title: title, isOn: isOn) {} }
        let filters = ["图片", "最近 7 天", "大于 100 MB"].map(filter)
        for path in [["个人", "合同"], ["个人", "工作", "合同"], ["个人", "工作", "很长很长很长很长的项目名称", "很长很长很长很长的合同名称"]] { for count in 0...3 { for toggles in [[], [toggle("按时间", false), toggle("只看这一层", false)], [toggle("正文", true), toggle("按时间", true), toggle("只看这一层", true)]] {
            let (model, source) = files(), field = NSTextField(), note = Comment(rawValue: "\(path) \(count) \(toggles.map(\.title))")
            var place = SearchToken(id: "at", source: "文件", title: path.last!, symbol: "folder", value: "at:" + path.joined(separator: "/"))
            place.trail = path.dropLast().map { SearchToken(id: $0, source: "文件", title: $0, symbol: "folder", value: "at:\($0)") }
            model.rewrite("", [place] + filters.prefix(count))
            source.update.last!(SearchBatch(items: [item("1")], isFinal: true, controls: toggles + [self.filter()]))
            let shown = Offstage(SearchView(model: model, field: field) {} run: { _ in }, width: SearchLayout.width, height: SearchLayout.height(of: model))
            let button = try #require(shown.labeled("筛选")).frame, typing = field.convert(field.bounds, to: nil)
            #expect(button.maxX == 660 && button.width > 50, note)
            #expect(typing.width >= 32 && typing.maxX <= (toggles.first.flatMap { shown.labeled($0.title) }?.frame ?? button).minX - 5, note)
            // 从左到右一个挨一个，都在打字的地方左边；放大镜占着 20 到 42。
            let crosses = try (["回到进入前的搜索"] + filters.prefix(count).map { "去掉「\($0.title)」" }).map { try #require(shown.labeled($0), note).frame }
            #expect(crosses[0].minX > 42 + 30 && crosses.last!.maxX <= typing.minX && zip(crosses, crosses.dropFirst()).allSatisfy { $0.maxX < $1.minX }, note)
            #expect(shown.labeled("标题1")?.frame.minX == SearchLayout.padding && shown.labeled("标题1")?.frame.width == SearchLayout.width - SearchLayout.padding * 2, note)   // 整个面板没有被撑宽
        } } }
    }
    /// 规格 search-modes 第 1 节。
    @Test func 模式在输入行里_放不下收成选中的一个_打字的地方不少于160_输入框不换() async throws {
        let source = ManualSource("文件", understandsTokens: true, categories: [.folders, .files, .commands])
        let model = SearchModel(center: CommandRouter.stub(), sources: [ManualSource("应用", categories: [.apps]), source], modes: .everything, images: SearchImages(icon: { _ in nil }, preview: { _ in nil }))
        model.open(); model.choose(.files); defer { model.close() }
        let field = NSTextField(), shown = Offstage(SearchView(model: model, field: field) {} run: { _ in }, width: SearchLayout.width, height: 400)
        func width() -> CGFloat { field.convert(field.bounds, to: nil).width }
        let names = ["全部", "应用", "文件夹", "文件", "命令"]
        func tabs() -> [String] { shown.elements.compactMap { $0.role == "AXButton" ? $0.label.flatMap { names.contains($0) ? $0 : nil } : nil } }
        #expect(tabs() == names && shown.labeled("文件")?.isSelected == true && shown.labeled("应用")?.isSelected == false && width() >= 160 && !shown.elements.contains { $0.role == "AXImage" })
        #expect(shown.window.makeFirstResponder(field))
        let editor = try #require(field.currentEditor()), home = field.superview
        model.rewrite("", ["图片", "最近 7 天", "大于 100 MB"].map { SearchToken(id: $0, source: "文件", title: $0, symbol: "", value: $0, isFilter: true) })
        source.update.last!(SearchBatch(items: [], isFinal: true, controls: [filter()]))
        #expect(await eventually { shown.labeled("筛选") != nil && tabs().isEmpty })
        #expect(shown.labeled("模式")?.value as? String == "文件" && width() >= 160, "\(width())")
        #expect(field.superview === home && field.currentEditor() === editor && shown.window.firstResponder === editor)
        model.rewrite("", [])
        #expect(await eventually { tabs() == names } && field.superview === home && field.currentEditor() === editor)
    }
    @Test func 原词重查时_只有按钮的一批不清掉列着的_位置换成真实路径以后也一样() {
        let source = ManualSource("a", understandsTokens: true), model = SearchModel(center: CommandRouter.stub(), sources: [source]); model.open(); defer { model.close() }
        let typed = token("at:~/文稿/报价", trail: []), real = token("at:~/Documents/报价", trail: [])
        model.rewrite("", [typed])
        let buttons = SearchBatch(items: [], isFinal: false, controls: [filter()])
        source.update.last!(buttons); #expect(model.isWaiting && model.controls.map(\.control.id) == ["filter"])
        let level = SearchControl(id: "level", title: "只看这一层", isOn: false) {}
        source.update.last!(SearchBatch(items: [item("1")], isFinal: true, controls: [level, filter()], place: real)); #expect(model.place == real)
        model.toggle(level, of: "a"); #expect(source.requests.last?.tokens == [real])
        source.update.last!(buttons); #expect(model.rows.map(\.id.item) == ["1"] && model.unavailable == nil && model.isLoading && model.controls.map(\.control.id) == ["level", "filter"])
        source.update.last!(SearchBatch(items: [], isFinal: false, controls: [filter()], counts: [.files: SearchCount(value: 0, isExact: false)])); #expect(model.selected?.unavailable == "正在重新确认")   // 真的答了，照旧
        model.type("词"); source.update.last!(buttons); #expect(model.rows.isEmpty)                    // 换了词，旧的不留
    }
    @Test func 从文件换到命令再换回来_不等结果就有筛选() {
        let source = ManualSource("文件", understandsTokens: true, categories: [.files, .folders]), commands = ManualSource("命令", categories: [.commands])
        let model = SearchModel(center: CommandRouter.stub(), sources: [source, commands]); defer { model.close() }
        let buttons = SearchBatch(items: [], isFinal: false, controls: [filter()])
        model.open(); model.choose(.files); model.type("报价"); source.update.last!(buttons); source.update.last!(SearchBatch(items: [item("1")], isFinal: true, controls: [filter()]))
        let asked = source.requests.count
        model.choose(.commands); #expect(source.requests.count == asked && !model.toggleMenu())
        model.choose(.files); #expect(source.requests.count == asked + 1 && source.requests.last?.text == "报价" && source.requests.last?.session == source.requests[asked - 1].session)   // 问的与上次一模一样
        source.update.last!(buttons); #expect(model.isWaiting && model.toggleMenu())
    }

    // MARK: 底栏的按键

    /// 画出来的底栏里从左到右的几个按键，连键带名称；没有列的念不到。
    private func hints(_ model: SearchModel) -> [String] {
        let list = shown(model)
        return view(model).hints.compactMap { hint in list.labeled(hint.title).map { ($0.frame.minX, "\(hint.key) \(hint.title)") } }.sorted { $0.0 < $1.0 }.map(\.1)
    }
    private func view(_ model: SearchModel) -> SearchView { SearchView(model: model, field: NSTextField()) {} run: { _ in } }
    private func shown(_ model: SearchModel) -> Offstage { Offstage(view(model), width: SearchLayout.width, height: SearchLayout.height(of: model)) }
    private func folder(_ id: String, in trail: String...) -> SearchResult {
        func token(_ name: String) -> SearchToken { SearchToken(id: name, source: "文件", title: name, symbol: "folder", value: "at:\(name)") }
        var row = item(id); row.enter = token(id); row.enter?.trail = trail.map(token)
        return row
    }

    // MARK: 没找到文件的那行小字（规格 search-extras 第 6 节）

    private func miss(_ run: @escaping @MainActor @Sendable () -> Void = {}) -> SearchBatch {
        SearchBatch(items: [], isFinal: true, emptyText: "没有结果\n查了：工作目录\n没查：个人", missNotice: SearchNotice(id: "miss", text: "没找到文件，个人文件夹没查", symbol: "", button: .init(id: "add", title: "添加目录…", symbol: "", staysOpen: true, effect: .run { run() }), category: .files))
    }
    private func finder() -> (model: SearchModel, apps: ManualSource, files: ManualSource) {
        let apps = ManualSource("应用", categories: [.apps]), files = ManualSource("文件", order: 20, understandsTokens: true, categories: [.folders, .files])
        let model = SearchModel(center: CommandRouter.stub(), sources: [apps, files], images: SearchImages(icon: { _ in nil }, preview: { _ in nil })); model.open(); model.type("流水")
        return (model, apps, files)
    }
    @Test func 别的来源有结果才画那行小字_不算结果_不抢选中_键盘走得到按钮() async {
        let (model, apps, files) = finder(), add = SearchModel.Stop.button("文件/miss", "add"); var ran = 0
        files.update.last!(miss()); #expect(model.strips.isEmpty && model.rows.isEmpty && model.selection == nil)                        // 应用还没答
        apps.update.last!(.finished([])); #expect(model.isEmptyResult && model.emptyText.hasPrefix("没有结果") && model.strips.isEmpty)   // 都没有，才是「没有结果」
        model.type("流水账"); files.update.last!(miss { ran += 1 }); apps.update.last!(.finished([item("账")]))
        #expect(model.blocks.map(\.heading) == ["应用", "文件"] && model.blocks.last?.id == .strip("文件/miss") && model.rows.count == 1 && model.selection?.item == "账" && model.focus == nil && model.summary == "应用 1 项")
        model.move(1); #expect(model.focus == add && model.selection == nil)
        #expect(model.press(add) { action in Task { guard case .run(let run) = action.effect else { return }; try await run() } }); #expect(await eventually { ran == 1 })
        model.move(-1); #expect(model.selection?.item == "账" && model.focus == nil)
        files.update.last!(.finished([item("文")])); #expect(model.strips.isEmpty && model.selection?.item == "账")
        model.choose(.files); files.update.last!(miss()); #expect(model.isEmptyResult && model.strips.isEmpty)                           // 只看文件时没有别的来源
    }
    @Test func 只有猜的应用不画那行小字_应用用不了时回车也不落到它的按钮上() {
        let (model, apps, files) = finder(); files.update.last!(miss())
        var guess = item("猜"); guess.isGuess = true; apps.update.last!(.finished([guess])); #expect(model.strips.isEmpty)
        model.type("词"); files.update.last!(miss()); var off = item("关"); off.unavailable = "没有开启"; apps.update.last!(.finished([off]))
        #expect(model.strips.count == 1 && model.focus == nil && model.selection?.item == "关"); model.move(1); #expect(model.focus == .button("文件/miss", "add"))
    }
    @Test func 写算式和网址时不画那行小字_有应用时照画() throws {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString); defer { try? FileManager.default.removeItem(at: folder) }
        let apps = ManualSource("应用", categories: [.apps]), files = ManualSource("文件", order: 20, understandsTokens: true, categories: [.folders, .files])
        let model = SearchModel(center: CommandRouter.stub(), sources: [MathSource { NSPasteboard.withUniqueName() }, WebSource(try browsing(folder: folder).webSearch), apps, files], images: SearchImages(icon: { _ in nil }, preview: { _ in nil })); model.open()
        for (text, title) in [("1280*0.85", "1,088"), ("example.com", "打开 example.com")] {
            model.type(text); files.update.last!(miss()); apps.update.last!(.finished([])); #expect(model.rows.map(\.item.title) == [title] && model.strips.isEmpty)
            apps.update.last!(.finished([item("账")])); #expect(model.rows.count == 2 && model.strips.count == 1)
        }
    }
    /// 画板 SearchExtraStates「没查个人文件夹」：组名下面紧接 44 高的一行，按钮靠右，离边 8。
    @Test func 那行小字的尺寸照画板() throws {
        let (model, apps, files) = finder(); apps.update.last!(.finished([item("账")])); func height() -> Int { Int(SearchLayout.content(of: model)) }   // 取整数，见 `搜索面板`
        #expect(height() == 16 + 28 + 44); files.update.last!(miss()); #expect(height() == 16 + 28 + 44 + 28 + 44)
        let shown = shown(model), button = try #require(shown.labeled("添加目录…")).frame, bottom = SearchLayout.height(of: model) - SearchLayout.footer - SearchLayout.padding
        #expect(shown.texts.contains("没找到文件，个人文件夹没查") && abs(button.maxX - (SearchLayout.width - 16)) < 1 && abs(button.midY - (bottom - 22)) < 1, "\(button)")
    }

    /// 去的正是选中行所在的文件夹：进去以后选中原来那一项。固定的行号不是路径，按文件认。
    @Test func 改写到选中行所在的文件夹_等那一层列出来才选_用户先动了就不抢() {
        let (model, source) = files()
        let place = SearchToken(id: "夹", source: "文件", title: "夹", symbol: "folder", value: "at:/夹", trail: [])
        func row(_ id: String, _ path: String) -> SearchResult { var row = item(id); row.quickLook = URL(filePath: path); row.container = place; return row }
        let listing = [row("/夹/甲", "/夹/甲"), row("/夹/乙", "/夹/乙")]
        func go() { source.update.last!(.finished([row("固定", "/夹/乙")])); model.rewrite("", [place]) }
        go(); #expect(model.selection == nil)
        source.update.last!(.partial([])); #expect(model.selection == nil)          // 浏览先交一批空的
        source.update.last!(.partial([listing[0]])); #expect(model.selection == nil)
        source.update.last!(.finished(listing)); #expect(model.selection?.item == "/夹/乙")
        #expect(model.leave()); source.update.last!(.finished([row("别的", "/别的"), row("固定", "/夹/乙")])); #expect(model.selection?.item == "固定")
        go(); source.update.last!(.partial([listing[0]])); model.move(1)
        source.update.last!(.finished(listing)); #expect(model.selection?.item == "/夹/甲")
        // 那一层里没有它：列完照常选第一项。
        model.leave(); go(); source.update.last!(.finished([listing[0]])); #expect(model.selection?.item == "/夹/甲")
    }
    private func files() -> (model: SearchModel, source: ManualSource) {
        let source = ManualSource("文件", understandsTokens: true), model = SearchModel(center: CommandRouter.stub(), sources: [source], images: SearchImages(icon: { _ in nil }, preview: { _ in nil }))
        model.open()
        return (model, source)
    }
    @Test func 底栏_选中的能进入_写Cmd下进入_失效的与展开动作层时不写() {
        let (model, source) = files()
        source.update.last!(.finished([folder("夹", in: "个人")])); #expect(hints(model) == ["⌘↓ 进入", "⌘K 更多动作"])
        model.toggleActions(); #expect(hints(model) == ["⌘K 更多动作"]); model.toggleActions()
        var gone = folder("夹", in: "个人"); gone.unavailable = "文件夹不在了"; source.update.last!(.finished([gone])); #expect(hints(model).isEmpty)
        var bare = folder("夹", in: "个人"); bare.actions.removeLast(); source.update.last!(.finished([bare]))
        #expect(hints(model) == ["⌘↓ 进入"] && SearchLayout.hasFooter(model))                               // 只有一个动作也有底栏
    }
    @Test func 底栏_浏览时选中的不能进入_写上一级_最外层与没有选中时不写() {
        let (model, source) = files()
        source.update.last!(.finished([folder("合同", in: "个人")])); model.enter()
        source.update.last!(.finished([item("文"), folder("里层", in: "个人", "合同")])); #expect(hints(model) == ["⌘↑ 上一级", "⌘K 更多动作"])
        model.move(1); #expect(hints(model) == ["⌘↓ 进入", "⌘K 更多动作"]); model.move(-1)
        model.leaveFolder(); source.update.last!(.finished([item("文")])); #expect(model.place?.title == "个人" && hints(model) == ["⌘K 更多动作"])
        model.leave(); model.rewrite("", [folder("合同", in: "个人").enter!]); source.update.last!(.finished([])); #expect(!SearchLayout.hasFooter(model))
    }
    @Test func 底栏_其他与以前一样_只有一个动作时没有() {
        let (model, source) = files()
        source.update.last!(.finished([item("1")])); #expect(hints(model) == ["⌘K 更多动作"])
        var single = item("1"); single.actions.removeLast(); source.update.last!(.finished([single])); #expect(!SearchLayout.hasFooter(model))
    }
    @Test func 底栏放不下时从左边省掉按键_状态不截() throws {
        let (model, source) = files()
        func status(_ count: Int) throws -> (hints: [String], isWhole: Bool) {
            let text = String(repeating: "字", count: count)
            source.update.last!(SearchBatch(items: [folder("夹", in: "个人")], isFinal: true, status: text))
            let shown = shown(model), all = shown.elements
            let whole = NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: 12)]).size().width
            return (hints(model), try #require(all.first { $0.value as? String == text || $0.label == text }).frame.width >= whole - 1)
        }
        #expect(try status(10).hints == ["⌘↓ 进入", "⌘K 更多动作"])
        for (count, kept) in [(39, ["⌘K 更多动作"]), (50, [])] { let found = try status(count); #expect(found.hints == kept && found.isWhole, "\(count) \(found)") }
    }
}

// MARK: 算数

extension 搜索规则 {
    private func value(_ text: String) -> String? { Arithmetic.evaluate(text).map { "\($0)" } }

    @Test func 算式照十进制算() {
        for (text, answer) in ["0.1+0.2": "0.3", "1280*0.85": "1088", "1280/4": "320", "1 / 3": "0.333333333333333", "1 / 3 * 3": "1", "1-1/3*3": "0", "2+3*4": "14", "(2+3)*4": "20", "-2^2": "-4", "2^-1": "0.5", "2^3^2": "512",
                               "50%": "0.5", "200+10%": "220", "200-10%": "180", "200*10%": "20", "200+10%*2": "200.2", "1,280*2": "2560", ".5*2": "1", "5*-3": "-15", "1+1 = ": "2", " １２８０×０．８５＝": "1088", "（１＋２）÷３": "1", "8−3=": "5",
                               "12345678901234567890+1": "12345678901234567891", "10^50/10^49": "10", "69830.2961^-4": "0.0000000000000000000420556612336389"] {
            #expect(value(text) == answer, "\(text)")
        }
        #expect(["1234567.5*1", "999*1", "1000*1", "-1234567*1", "0.0001*1"].map { Arithmetic.grouped(Arithmetic.evaluate($0)!) } == ["1,234,567.5", "999", "1,000", "-1,234,567", "0.0001"])
    }
    @Test func 像日期和编号的_两边有空格或写了等号才算() {
        for text in ["2026-12-25", "010-1234", "(010)-1234", "5-3", "2026-12 - 25", "3/4", "3 /4", "2026/12", "2026/12/25", "12/25/2026", "3/4/5"] {
            #expect(value(text) == nil && value(text + "=") != nil, "\(text)")
        }
        #expect(["2026 - 12 - 25", "3 / 4", "2026 / 12", "1280/4", "100/5/2", "(3/4)", "1.5/2", "5-3+1"].allSatisfy { value($0) != nil })
        // 写的是除号就不是日期。
        for (text, answer) in ["6÷2": "3", "2000÷4": "500", "３÷４": "0.75", "12÷25÷2": "0.24"] { #expect(value(text) == answer, "\(text)") }
        #expect(value("３／４") == nil)
    }
    @Test func 只有一个数_没写完_除以零_溢出都没有结果_乱打不崩() {
        for text in ["", " ", "=", "5", "-5", "(5)", "5=", "1,280", "12*", "12*5.", "(1+2", "1+2)", "1++", "()", "1 2+3", "12,5*2", "1.2.3+1", "5%3", "2(3)", "1+1==", "1/0", "1/(2-2)", "0^-1", "2^0.5", "10^200", "2^200", "9^999999999999", "0.5^500", "1e5+1", "报价+1", "²+1", "/1/2", "sin(1)+1"] {
            #expect(value(text) == nil, "\(text)")
        }
        #expect(value(String(repeating: "(", count: 32) + "1+1" + String(repeating: ")", count: 32)) == "2" && value(String(repeating: "(", count: 33) + "1+1" + String(repeating: ")", count: 33)) == nil)
        #expect(value("1+" + String(repeating: "0", count: 197) + "1") == "2" && value("1+" + String(repeating: "0", count: 198) + "1") == nil)   // 200 与 201 个字
        var random = SystemRandomNumberGenerator(), symbols = Array("0123456789+-*/^%().,= ×÷（）％＝a合é🧮")
        symbols += symbols.prefix(17)
        for _ in 0..<3000 { let text = String((0..<Int.random(in: 0...210, using: &random)).map { _ in symbols.randomElement(using: &random)! }); _ = Arithmetic.evaluate(text); _ = WholeInput.isWhole(text) }
    }
    @Test func 整串像算式的才不提标签() {
        #expect(["1280/", "3/4=", "(1+2)/3", " -3/4", ".5/2", "１／２", "2026/12", "12÷", "+1/2", "1,280/4 = "].allSatisfy(WholeInput.isWhole))
        #expect(["", " ", "/1/2", "／1", "~/1", "合同/1", "1/合同", "3/4=5", "=3/4", "*3/4", "%", ")1/2", "v1/2", "1/2 a"].allSatisfy { !WholeInput.isWhole($0) })
    }
    @Test func 结果在第一行_没有组名_默认选中_带着标签和别的类别里没有() throws {
        let commands = ManualSource("命令", categories: [.commands]), files = ManualSource("文件", order: 20, understandsTokens: true, categories: [.files]), board = NSPasteboard.withUniqueName(); defer { board.releaseGlobally() }
        let model = SearchModel(center: CommandRouter.stub(), sources: [commands, files, MathSource { board }]); model.open(); model.type("1280*0.85 =")
        func texts() -> [String] { model.rows.map(\.item.title) }
        #expect(texts() == ["1,088"] && model.selection?.source == MathSource.id && model.isLoading && !model.isWaiting && model.placeholder == "搜索")
        var command = item("命"), file = item("文"); command.category = .commands; file.category = .files
        commands.update.last!(.finished([command])); files.update.last!(.finished([file]))
        #expect(texts() == ["1,088", "标题命", "标题文"] && model.blocks.map(\.heading) == [nil, "命令", "文件"] && model.selection?.source == MathSource.id && model.summary == "1,088，命令 1 项，文件 1 项")
        model.refresh(); #expect(model.selection?.source == MathSource.id && model.unavailable == nil)
        model.choose(.files); #expect(texts().isEmpty)
        model.choose(.all); model.rewrite("1+1", [SearchToken(id: "1", source: "文件", title: "PDF", symbol: "", value: "ext:pdf", isFilter: true)]); #expect(texts().isEmpty)
        model.clear(); model.type("12*"); commands.update.last!(.finished([])); files.update.last!(.finished([])); #expect(model.isEmptyResult)
    }
    @Test func 复制的数不带千分位_也能连算式一起复制() async throws {
        let board = NSPasteboard.withUniqueName(); defer { board.releaseGlobally() }
        let model = SearchModel(center: CommandRouter.stub(), sources: [MathSource { board }]); model.open(); model.type(" 1280×0.85＝")
        let actions = try #require(model.selected?.offered); #expect(actions.map(\.title) == ["复制", "复制算式和结果"])
        try await actions[0].perform(); #expect(board.string(forType: .string) == "1088")
        try await actions[1].perform(); #expect(board.string(forType: .string) == "1280×0.85 = 1088")
    }
    @Test func 装配好的应用里就有算数_复制到交入用的那个剪贴板() async throws {
        let board = NSPasteboard.withUniqueName(), folder = temporaryFolder(); defer { board.releaseGlobally(); try? FileManager.default.removeItem(at: folder) }
        let app = Composition(defaults: try #require(UserDefaults(suiteName: folder.appending(path: "defaults").path)), dataFolder: folder, pasteboard: board, registrations: [.hostIntake], plugins: [])
        let model = SearchModel(center: app.center, sources: app.makeSearchSources()); model.open(); defer { model.close() }
        #expect(model.placeholder == "搜索" && !model.rows.contains(where: \.isAnswer)); model.type("1280/4")
        try await #require(model.pending).perform(); #expect(model.selected?.item.title == "320" && board.string(forType: .string) == "320")
    }
    /// 藏好的又露出来过：旁白多念一个「搜索」，用的还是系统的语言。
    @Test func 输入行的放大镜不念() {
        let model = SearchModel(center: CommandRouter.stub(), sources: [MathSource { NSPasteboard.withUniqueName() }]); model.open()
        let shown = Offstage(SearchView(model: model, field: NSTextField()) {} run: { _ in }, width: SearchLayout.width, height: SearchLayout.height(of: model))
        #expect(!shown.elements.isEmpty && !shown.elements.contains { $0.role == "AXImage" })
    }
    /// 画板 SearchMaybe。
    @Test func 结果那一行高56_念得出() throws {
        let model = SearchModel(center: CommandRouter.stub(), sources: [MathSource { NSPasteboard.withUniqueName() }]); model.open(); model.type("1280*0.85")
        #expect(Int(SearchLayout.content(of: model)) == 16 + 56)
        let shown = Offstage(SearchView(model: model, field: NSTextField()) {} run: { _ in }, width: SearchLayout.width, height: SearchLayout.height(of: model))
        let row = try #require(shown.labeled("1,088")); #expect(row.frame.height == 56 && row.isSelected && row.actions.map(\.name) == ["复制算式和结果"])
        model.type("10^37+0.5"); #expect(Int(SearchLayout.content(of: model)) == 16 + 56)
    }
    /// 没选中时回车执行的是别的行，不能还写着「⏎ 复制」。旁白不念这几个字，只能看画面。
    @Test func 选中结果时右边才写回车复制() throws {
        let commands = ManualSource("命令", categories: [.commands]), model = SearchModel(center: CommandRouter.stub(), sources: [commands, MathSource { .withUniqueName() }]); model.open(); model.type("1280*0.85")
        commands.update.last!(.finished([item("命")]))
        func hasHint(_ look: NSAppearance.Name) throws -> Bool {
            let shown = Offstage(SearchView(model: model, field: NSTextField()) {} run: { _ in }, width: SearchLayout.width, height: SearchLayout.height(of: model), look), whole = shown.view.bounds
            let row = try #require(shown.labeled("1,088")).frame, image = try #require(shown.view.bitmapImageRepForCachingDisplay(in: whole)); shown.view.cacheDisplay(in: whole, to: image)
            let scale = CGFloat(image.pixelsWide) / whole.width
            func brightness(_ x: CGFloat, _ y: CGFloat) -> CGFloat { image.colorAt(x: Int(x * scale), y: Int(y * scale))?.usingColorSpace(.sRGB).map { $0.redComponent + $0.greenComponent + $0.blueComponent } ?? 0 }
            let blank = brightness(row.midX, row.midY)
            return stride(from: row.maxX - 60, to: row.maxX - 12, by: 0.5).contains { x in stride(from: row.midY - 6, to: row.midY + 6, by: 0.5).contains { abs(brightness(x, $0) - blank) > 0.3 } }
        }
        for look in [NSAppearance.Name.aqua, .darkAqua] {
            model.select(SearchModel.RowID(source: MathSource.id, item: "result")); #expect(try hasHint(look), "\(look.rawValue)")
            model.move(1); #expect(model.selected?.item.title == "标题命"); #expect(try !hasHint(look), "\(look.rawValue)")
        }
    }

    // MARK: 网址与搜网页（画板 SearchMaybe）

    @Test func 只认http与https_没写协议的要后缀常见_补https() {
        func open(_ text: String) -> String? { WholeInput.web(text)?.absoluteString }
        #expect(open("example.com") == "https://example.com" && open(" Example.COM/help?a=1#b ") == "https://Example.COM/help?a=1#b" && open("a.b-c.com.cn:8080/x") == "https://a.b-c.com.cn:8080/x")
        #expect(open("http://example.com") == "http://example.com" && open("HTTPS://例子/x") != nil && open("localhost:3000") == "https://localhost:3000" && open("localhost:3000/a") == "https://localhost:3000/a")
        #expect(open("example.com.au") == "https://example.com.au" && open("www.a.edu.au/x") == "https://www.a.edu.au/x")
        for text in ["报告.zip", "v2.0", "a.md", "Safari.app", "logo.ai", "main.cc", "run.sh", "localhost", "example", "1.5", "192.168.1.1", "a@example.com", "bell.au", "my.song.au", "example.com.", ".com", "例子.com", "example.com 帮助",
                     "file:///etc/hosts", "file:/a.com", "javascript:alert(1)", "mailto:a@example.com", "popdo://x", "ftp://example.com", "https://", "https:/example.com", "example.com:99999", "example.com:+80", "合同/报价", "/example.com", ""] {
            #expect(open(text) == nil, "\(text)")
        }
    }
    @Test func 整串像网址的才不提标签() {
        #expect(["example.com/", "example.com/help", "http:/", "https:/", "https://exam", " HTTPS://a.com/b c", "localhost:3000/"].allSatisfy(WholeInput.isWhole))
        #expect(["合同/", "合同/报价", "a.md/", "报告.zip/1", "file:/", "javascript:/", "example.com 合同/", "看 https://a.com/"].allSatisfy { !WholeInput.isWhole($0) })
    }
    @Test func 搜的字照网址规则编码() {
        #expect(WebEngine.bing.url(for: "C++ a&b=1#2 %")?.absoluteString == "https://www.bing.com/search?q=C%2B%2B%20a%26b%3D1%232%20%25")
        #expect(WebEngine.baidu.url(for: "涂料")?.absoluteString == "https://www.baidu.com/s?wd=%E6%B6%82%E6%96%99")
        #expect(WebEngine.google.url(for: "a/b?")?.absoluteString == "https://www.google.com/search?q=a%2Fb%3F")
        #expect(WebEngine.allCases.map(\.title) == ["必应", "百度", "Google"])
    }
    private final class Browser { var opened: [String] = [] }
    private func browsing(_ browser: Browser = Browser(), defaults: UserDefaults? = nil, folder: URL) throws -> Composition {
        Composition(defaults: try #require(defaults ?? UserDefaults(suiteName: folder.appending(path: "defaults").path)), dataFolder: folder, openWeb: { browser.opened.append($0.absoluteString); return true }, registrations: [], plugins: [])
    }
    @Test func 打开那一行排在应用与命令后面_文件晚到不挪它_点了才交给浏览器() async throws {
        let folder = temporaryFolder(); defer { try? FileManager.default.removeItem(at: folder) }
        let browser = Browser(), web = WebSource(try browsing(browser, folder: folder).webSearch)
        let commands = ManualSource("命令", categories: [.commands]), apps = ManualSource("应用", order: 10, categories: [.apps])
        let files = ManualSource("文件", order: 20, understandsTokens: true, categories: [.files])
        let model = SearchModel(center: CommandRouter.stub(), sources: [commands, apps, files, web]); model.open(); model.type("example.com/help")
        func texts() -> [String] { model.rows.map(\.item.title) }
        #expect(texts() == ["打开 example.com/help"] && model.selection?.source == WebSource.id && model.placeholder == "搜索" && model.blocks.map(\.heading) == [nil])
        var command = item("命"), app = item("应"), file = item("文"); command.category = .commands; app.category = .apps; file.category = .files
        files.update.last!(.finished([file])); #expect(texts() == ["打开 example.com/help", "标题文"] && model.blocks.map(\.heading) == [nil, "文件"] && model.selection?.source == WebSource.id)
        commands.update.last!(.finished([command]))
        #expect(texts() == ["标题命", "打开 example.com/help", "标题文"] && model.blocks.map(\.heading) == ["命令", nil, "文件"] && model.selection?.source == WebSource.id)
        apps.update.last!(.finished([app]))   // 应用晚到，排到它前面，不抢选中
        #expect(texts() == ["标题命", "标题应", "打开 example.com/help", "标题文"] && model.blocks.map(\.heading) == ["命令", "应用", nil, "文件"] && model.selection?.source == WebSource.id)
        #expect(browser.opened.isEmpty)
        model.select(SearchModel.RowID(source: WebSource.id, item: "open")); try await #require(model.pending).perform(); #expect(browser.opened == ["https://example.com/help"])
        model.choose(.files); #expect(!texts().contains("打开 example.com/help"))
    }
    @Test func 只有打开那一行时_高44_念得出名称() throws {
        let folder = temporaryFolder(); defer { try? FileManager.default.removeItem(at: folder) }
        let model = SearchModel(center: CommandRouter.stub(), sources: [WebSource(try browsing(folder: folder).webSearch)]); model.open(); model.type("example.com/help")
        #expect(Int(SearchLayout.content(of: model)) == 16 + 44 && model.summary == "打开 example.com/help" && !model.isEmptyResult)
        let shown = Offstage(SearchView(model: model, field: NSTextField()) {} run: { _ in }, width: SearchLayout.width, height: SearchLayout.height(of: model))
        let row = try #require(shown.labeled("打开 example.com/help")); #expect(row.frame.height == 44 && row.isSelected)
    }
    @Test func 搜网页用哪一个记得住_认不出的按必应() throws {
        let folder = temporaryFolder(); defer { try? FileManager.default.removeItem(at: folder) }
        let defaults = try #require(UserDefaults(suiteName: folder.appending(path: "defaults").path))
        let first = try browsing(defaults: defaults, folder: folder)
        #expect(first.webSearch.engine == .bing)
        first.webSearch.choose(.baidu)
        #expect(try browsing(defaults: defaults, folder: folder).webSearch.engine == .baidu)
        for old in [#"{}"#, #"{"engine":"别的"}"#] {
            struct Raw: Codable { var engine: String? }
            try first.vault.preferences("host.search", version: 1).save(JSONDecoder().decode(Raw.self, from: Data(old.utf8)))
            #expect(try browsing(defaults: defaults, folder: folder).webSearch.engine == .bing, "\(old)")
        }
        defaults.set(stored(#"{"engine":"baidu"}"#), forKey: "preferences.host.search")   // 上一版存下的原样
        #expect(try browsing(defaults: defaults, folder: folder).webSearch.engine == .baidu)
    }
    @Test func 设置的搜索页有搜网页用一行() throws {
        let folder = temporaryFolder(); defer { try? FileManager.default.removeItem(at: folder) }
        let app = Composition(defaults: try #require(UserDefaults(suiteName: folder.appending(path: "defaults").path)), dataFolder: folder)
        #expect(app.pluginCenter.sections(of: "search").contains { if case .page(order: 30) = $0.slot { true } else { false } })
        for look in [NSAppearance.Name.aqua, .darkAqua] {
            let shown = Offstage(WebSearchRow(web: app.webSearch), width: 480, height: 60, look)
            #expect(shown.labeled("搜网页用") != nil, "\(look.rawValue)")
        }
    }
}

/// 分组、类别与提示条（规格 search-navigation 第 1 节）。
@MainActor @Suite struct 搜索分组 {
    let commands = ManualSource("命令", categories: [.commands]), apps = ManualSource("应用", order: 10, categories: [.apps])
    let files = ManualSource("文件", order: 20, understandsTokens: true, categories: [.folders, .files]), other = ManualSource("交入", order: 5)
    let place = SearchToken(id: "1", source: "文件", title: "合同", symbol: "folder", value: "at:/合同", trail: [])
    func model(_ text: String = "词") -> SearchModel {
        let model = SearchModel(center: CommandRouter.stub(), sources: [commands, apps, files, other], images: SearchImages(icon: { _ in nil }, preview: { _ in nil }))
        model.open(); model.type(text)
        return model
    }
    func row(_ id: String, _ category: SearchCategory? = nil, level: Int = 0, isDeeper: Bool = false, run: @escaping @MainActor @Sendable () -> Void = {}) -> SearchResult {
        var row = item(id, level: level, run: run); row.category = category; row.isDeeper = isDeeper
        return row
    }
    func ids(_ model: SearchModel) -> [String] { model.rows.map(\.id.item) }
    func titles(_ model: SearchModel) -> [SearchCategory] { model.blocks.compactMap(\.title) }
    /// 取整数，见 `搜索面板`。
    func height(_ model: SearchModel) -> Int { Int(SearchLayout.content(of: model)) }

    @Test func 命令与应用看谁更像_文件夹与文件固定在后_交入的不归类垫底() {
        let model = model()
        files.update.last!(.finished([row("文", .files), row("夹", .folders), row("没给")])); other.update.last!(.finished([row("交")]))
        commands.update.last!(.finished([row("命", level: 1)])); apps.update.last!(.finished([row("应", level: 1)]))
        #expect(ids(model) == ["命", "应", "夹", "文", "交", "没给"] && titles(model) == [.commands, .apps, .folders, .files])
        model.type("词二")
        commands.update.last!(.finished((0..<6).map { row("命\($0)", level: 3) }))
        apps.update.last!(.finished([row("应", level: 2)])); #expect(titles(model) == [.apps, .commands] && model.selection?.item == "命0")   // 组末一行不把命令带到前面
    }
    @Test func 每组至多四条_其余收成一行_执行它只看那一类() {
        let model = model()
        commands.update.last!(.finished((0..<7).map { row("命\($0)") })); apps.update.last!(.finished((0..<4).map { row("应\($0)") }))
        files.update.last!(SearchBatch(items: (0..<50).map { row("文\($0)", .files) }, isFinal: true, counts: [.files: SearchCount(value: 200, isExact: false)])); other.update.last!(.finished([]))
        let totals = model.rows.filter { $0.total != nil }
        #expect(totals.map(\.item.title) == ["全部命令", "全部文件"] && totals.map(\.total) == [SearchCount(value: 7, isExact: true), SearchCount(value: 200, isExact: false)])   // 正好四条的没有
        #expect(totals.map(\.spokenDetail) == ["7 项", "200 多项"] && model.rows.count == 5 + 4 + 5)
        model.select(totals[1].id); #expect(model.opening == .files)
        model.choose(.files)
        #expect(files.requests.last?.scope == [.files] && files.requests.last?.text == "词" && commands.requests.count == 2 && apps.requests.count == 2)   // 没有这一类的不问
        files.update.last!(.finished((0..<50).map { row("文\($0)", .files) } + [row("夹", .folders)]))
        #expect(ids(model).count == 50 && titles(model).isEmpty && !model.isLoading && model.selection?.item == "文0")
    }
    @Test func 数不准的写至少这么多_没答完或有没列的() {
        let model = model()
        files.update.last!(.partial((0..<5).map { row("文\($0)", .files) })); #expect(model.rows.last?.total == SearchCount(value: 5, isExact: false))
        files.update.last!(SearchBatch(items: (0..<5).map { row("文\($0)", .files) }, unlisted: ["更多"], isFinal: true)); #expect(model.rows.last?.total?.isExact == false)
        files.update.last!(.finished((0..<5).map { row("文\($0)", .files) })); #expect(model.rows.last?.total?.isExact == true)
    }
    @Test func 只有一组时不画组名也不限条数_全部答完才展开_之后不再收回() {
        let model = model()
        commands.update.last!(.finished([])); other.update.last!(.finished([])); files.update.last!(.finished((0..<9).map { row("文\($0)", .files) }))
        #expect(model.rows.count == 5 && titles(model) == [.files])
        apps.update.last!(.finished([])); #expect(model.rows.count == 9 && titles(model).isEmpty && model.rows.allSatisfy { $0.total == nil })
        model.refresh(); #expect(model.isLoading && model.rows.count == 9 && titles(model).isEmpty)
    }
    @Test func 先到的被选中_又来60条更像的_移开再按回去还是它() async {
        let model = model()
        var ran: [String] = []
        for source in [commands, apps, other] { source.update.last!(.finished([])) }
        let old = row("旧", .files, level: 3) { ran.append("旧") }, better = (0..<60).map { row("新\($0)", .files) }
        files.update.last!(.partial([old])); #expect(model.selection?.item == "旧")
        files.update.last!(.partial(better + [old]))
        #expect(ids(model) == ["新0", "新1", "新2", "新3", "旧", "all.files"] && model.selection?.item == "旧")
        model.move(-1); #expect(ids(model).contains("旧") && model.selection?.item == "新3")
        model.move(1); #expect(model.selection?.item == "旧" && model.selected?.unavailable == nil)
        // 挤出了结果也一样，而且不占那四条的名额。
        files.update.last!(SearchBatch(items: Array(better.prefix(50)), unlisted: Set(better.suffix(10).map(\.id) + ["旧"]), isFinal: false))
        model.move(-1); model.move(1)
        #expect(model.selection?.item == "旧" && ids(model).count == 6)
        try? await model.pending?.perform(); #expect(ran == ["旧"])
        model.type("换词"); files.update.last!(.partial(better + [old])); #expect(!ids(model).contains("旧"))
    }
    @Test func 失效的行留在自己那组的原位() {
        let model = model(), folders = [row("夹1", .folders), row("夹2", .folders)], texts = [row("文1", .files), row("文2", .files)]
        for source in [apps, other] { source.update.last!(.finished([])) }
        commands.update.last!(.finished([])); files.update.last!(.finished(folders + texts))
        model.select(.init(source: "文件", item: "夹2")); model.rewrite("词", [])
        files.update.last!(.finished([folders[0]] + texts)); commands.update.last!(.finished([row("命1"), row("命2")]))   // 上面多出一组，它也不掉进别的组
        for source in [apps, other] { source.update.last!(.finished([])) }
        #expect(ids(model) == ["命1", "命2", "夹1", "夹2", "文1", "文2"] && model.selected?.unavailable == "已失效，请重新选择" && model.pending == nil)
        // 整组都没有了，它还在。
        model.rewrite("词", []); files.update.last!(.finished(texts)); commands.update.last!(.finished([]))
        for source in [apps, other] { source.update.last!(.finished([])) }
        #expect(ids(model) == ["夹2", "文1", "文2"] && titles(model) == [.folders, .files])
    }
    @Test func 按住Cmd时来了新结果_数字对应的行不变_那行没了就不起作用() {
        let model = model()
        commands.update.last!(.finished([])); files.update.last!(.partial([row("文1", .files, level: 1), row("文2", .files, level: 1), row("文3", .files, level: 1)]))
        model.number(true)
        func numbers() -> [String: Int] { model.rows.reduce(into: [:]) { $0[$1.id.item] = model.number(of: $1.id) } }
        #expect(numbers() == ["文1": 1, "文2": 2, "文3": 3])
        apps.update.last!(.finished([row("应")])); files.update.last!(.finished([row("文0", .files), row("文1", .files, level: 1), row("文3", .files, level: 1)]))
        model.number(true)   // 又按下 ⇧ 之类，⌘ 没松开过
        #expect(numbers() == ["文1": 1, "文3": 3] && !model.pick(2) && !model.pick(4))
        #expect(model.pick(3) && model.selection?.item == "文3")
        model.number(false); model.number(true); #expect(numbers()["应"] == 1)
    }
    @Test func 按着Cmd粘贴或换模式_新列表重新编号_编好后同样不变() {
        let model = model()
        func numbers() -> [String: Int] { model.rows.reduce(into: [:]) { $0[$1.id.item] = model.number(of: $1.id) } }
        commands.update.last!(.finished([row("旧1"), row("旧2"), row("旧3")])); model.number(true); #expect(numbers()["旧3"] == 3)
        model.type("粘贴的"); #expect(!model.pick(1))   // 还没有结果
        commands.update.last!(.finished([row("新1"), row("旧3")])); #expect(numbers() == ["新1": 1, "旧3": 2])
        apps.update.last!(.finished([row("应")])); files.update.last!(.partial([row("文", .files)])); #expect(numbers() == ["新1": 1, "旧3": 2])
        #expect(model.pick(2) && model.selection?.item == "旧3" && model.pick(1) && model.selection?.item == "新1")
        model.choose(.files); files.update.last!(.finished([row("文", .files)])); #expect(numbers() == ["文": 1])
        model.number(false); model.type("又换"); commands.update.last!(.finished([row("命")])); #expect(numbers().isEmpty)
        model.number(true); model.close(); model.open(); commands.update.last!(.finished([row("命")])); #expect(numbers().isEmpty)   // 收起后听不到松开
    }
    @Test func 浏览时各十个全都列出_这一层在前_中间一道分界() {
        let model = model("")
        model.rewrite("", [place])
        files.update.last!(.finished((0..<10).map { row("夹\($0)", .folders) } + (0..<10).map { row("文\($0)", .files) }))
        #expect(ids(model).count == 20 && titles(model) == [.folders, .files] && model.rows.allSatisfy { $0.total == nil } && !model.blocks.contains(where: \.isFirstDeeper))
        model.type("2")
        files.update.last!(.finished([row("深", .files, isDeeper: true), row("浅", .files, level: 3), row("深2", .files, level: 1, isDeeper: true), row("夹深", .folders, isDeeper: true)]))
        #expect(ids(model) == ["夹深", "浅", "深", "深2"] && model.blocks.filter(\.isFirstDeeper).map(\.id) == [.row(.init(source: "文件", item: "深"))])   // 没有这一层的，上面不画线
        #expect(height(model) == 16 + 28 * 2 + 44 * 4 + 13)
    }
    @Test func 模式换词不丢_进文件夹也记着_收起才回到首个模式_原词重试不变() {
        let model = model()
        #expect(model.modes == [.all, .apps, .folders, .files, .commands] && model.showsModes)
        model.choose(.files); model.type("另一个词"); #expect(model.mode == .files && files.requests.last?.scope == [.files])
        model.rewrite("另一个词", []); #expect(model.mode == .files)
        model.rewrite("", [place]); #expect(model.mode == .files && !model.showsModes && files.requests.last?.isAll == true)
        model.choose(.folders); model.close(); #expect(model.mode == .all)
        model.open(); #expect(model.showsModes && files.requests.last?.isAll == true)
        for wanted in [SearchMode.apps, .folders, .files, .commands, .all] { #expect(model.step(1) && model.mode == wanted) }
    }
    @Test func 提示条放进所属的组_没写类别的在末尾() {
        let model = model()
        for source in [commands, other] { source.update.last!(.finished([])) }
        apps.update.last!(.finished([row("应")]))
        files.update.last!(SearchBatch(items: [row("文", .files)], isFinal: true, notices: [SearchNotice(id: "末", text: "末尾"), SearchNotice(id: "夹", text: "略过了 3 个", category: .folders)]))
        #expect(model.blocks.map(\.id) == [.row(.init(source: "应用", item: "应")), .strip("文件/夹"), .row(.init(source: "文件", item: "文")), .strip("文件/末")] && titles(model) == [.apps, .folders, .files])
        #expect(height(model) == 16 + (28 + 44) * 2 + (28 + 48) + 48)
    }

    // MARK: 固定（规格 search-extras 第 2 节）

    func pin(_ id: String, _ category: SearchCategory, at time: Double) -> SearchResult {
        var row = row(id, category); row.pinnedAt = Date(timeIntervalSince1970: time)
        if category != .apps { row.subtitle = "工作" }
        row.actions.append(.init(id: "unpin", title: "取消固定", symbol: "pin.slash", staysOpen: true, effect: .run {}))
        return row
    }
    /// 刚打开：应用 4 个、文件 5 个，固定的先后是交错的。
    func opened(_ apps: [SearchResult], _ files: [SearchResult], _ notices: [SearchNotice] = []) -> SearchModel {
        let model = model(""); fill(model, apps, files, notices)
        return model
    }
    func fill(_ model: SearchModel, _ apps: [SearchResult], _ files: [SearchResult], _ notices: [SearchNotice] = []) {
        self.files.update.last!(SearchBatch(items: files, isFinal: true, notices: notices)); self.apps.update.last!(.finished(apps))
        commands.update.last!(.finished((0..<6).map { row("命\($0)") })); other.update.last!(.finished([]))
    }
    @Test func 固定九个只画四行加全部固定_命令露得出来_执行就地展开_收起后恢复() async throws {
        let nine = (0..<9).map { pin("固\($0)", $0 % 2 == 0 ? .files : .apps, at: Double($0)) }, some = nine.filter { $0.category == .apps }, others = nine.filter { $0.category == .files }
        let model = opened(some, others.reversed())
        #expect(ids(model).prefix(6) == ["固0", "固1", "固2", "固3", "all.pinned", "命0"] && model.rows.count == 11 && model.selection?.item == "固0")   // 命令照旧全列
        #expect(model.blocks.compactMap(\.heading) == ["固定", "命令"] && titles(model) == [.commands])
        let total = model.rows[4]; #expect(total.item.title == "全部固定" && total.total == SearchCount(value: 9, isExact: true) && total.spokenDetail == "9 项")
        #expect(28 + 50 * 2 + 44 * 2 + 36 + 28 + 44 < Int(SearchLayout.maxContent) && model.summary.isEmpty)
        #expect(view(model).texts.contains("固定") && view(model).labeled("全部固定")?.value as? String == "9 项")
        model.select(total.id); #expect(model.opening == nil && !model.hasMoreActions); model.toggleActions(); #expect(!model.isActionsOpen)
        try await model.pending?.perform()
        #expect(ids(model).prefix(10) == nine.map(\.id)[...] + ["命0"] && model.selection?.item == "固4")
        model.close(); model.open(); fill(model, some, others); #expect(ids(model)[4] == "all.pinned")
        model.type("词"); fill(model, some, others); #expect(model.blocks.allSatisfy { $0.heading != "固定" })   // 查找时在各自的组里
    }
    @Test func 正好四个没有全部固定_没有固定的不画组名() {
        let model = opened([pin("甲", .apps, at: 1)], [pin("乙", .files, at: 2), pin("丙", .folders, at: 3), pin("丁", .files, at: 0)])
        #expect(ids(model).prefix(5) == ["丁", "甲", "乙", "丙", "命0"] && model.rows.allSatisfy { $0.total == nil })
        let bare = opened([], []); #expect(ids(bare) == (0..<6).map { "命\($0)" } && bare.blocks.allSatisfy { $0.heading == nil } && height(bare) == 16 + 44 * 6)
    }
    @Test func 有选目录卡又有固定的_卡在最上_默认选中第一个固定的() {
        let card = SearchNotice(id: "卡", text: "选几个文件夹", button: .init(id: "开始", title: "开始", symbol: "", run: {}), category: .files, options: [SearchControl(id: "a", title: "桌面", isOn: true) {}])
        let model = opened([], [pin("乙", .files, at: 2)], [card])
        #expect(model.blocks.prefix(2).map(\.id) == [.strip("文件/卡"), .row(.init(source: "文件", item: "乙"))] && model.blocks[1].heading == "固定" && model.selection?.item == "乙" && model.focus == nil)
    }
    @Test func 固定的旁白都念已固定_换组只念命令() {
        let model = opened([pin("甲", .apps, at: 1)], []); #expect(model.selected?.spokenDetail.contains("已固定") == true && model.group == nil)
        model.move(1); #expect(model.group == .commands)
        var drawn = pin("乙", .files, at: 2); drawn.accessories = [.symbol("pin.fill", name: "已固定")]
        model.type("词"); fill(model, [], [drawn]); #expect(model.rows.first { $0.id.item == "乙" }!.spokenDetail.components(separatedBy: "已固定").count == 2)
        drawn.accessories = [.symbol("pin.fill", name: "Pinned")]   // 看图标认，来源写的是别的字也不再念一遍
        fill(model, [], [drawn]); let spoken = model.rows.first { $0.id.item == "乙" }!.spokenDetail; #expect(spoken.contains("Pinned") && !spoken.contains("已固定"))
    }
    @Test func 不在了的变灰_更多动作里只剩取消固定() async throws {
        var lost = pin("乙", .files, at: 1); lost.verify = { "不在了" }
        let model = opened([], [lost])
        var ran = 0; model.confirm { ran += 1 }
        #expect(await eventually { model.status == "不在了" } && ran == 0 && model.pending == nil && model.hasMoreActions)
        #expect(view(model).labeled("标题乙")?.actions.map(\.name) == ["取消固定"])
        model.toggleActions(); #expect(model.actions.map(\.title) == ["取消固定"] && model.canAct && model.pending?.id == "unpin")
        model.confirm { ran += 1 }; #expect(ran == 1)
        // 按下「取消固定」才发现不在了：动作层留着，再按一次就行。
        model.close(); model.open(); fill(model, [], [lost]); model.toggleActions(); model.selectAction("unpin"); model.confirm { ran += 1 }
        #expect(await eventually { model.status == "不在了" } && ran == 1 && model.pending?.id == "unpin")
        // 没有固定的照旧什么也不给。
        var plain = row("丙", .files); plain.verify = { "文件不在原处了" }
        model.type("词"); fill(model, [], [plain]); model.select(.init(source: "文件", item: "丙")); model.confirm {}
        #expect(await eventually { model.status == "文件不在原处了" } && !model.hasMoreActions); model.toggleActions(); #expect(!model.isActionsOpen)
    }

    // MARK: 可能是（规格 search-extras 第 5 节）

    func guess(_ id: String) -> SearchResult { var row = row(id, level: 3); row.subtitle = "应用程序"; row.isGuess = true; return row }
    /// 除了 `names` 里的，都答「没有」。
    func answerNothing(except names: String...) { for source in [commands, apps, files, other] where !names.contains(source.descriptor.id) { source.update.last!(.finished([])) } }
    @Test func 只有猜的_全部答完才选中第一个_组名写可能是_不写没有结果() {
        let model = model()
        apps.update.last!(.finished([guess("甲"), guess("乙")])); commands.update.last!(.finished([])); other.update.last!(.finished([]))
        #expect(ids(model) == ["甲", "乙"] && model.selection == nil && model.pending == nil && model.focus == nil)   // 文件还在查
        files.update.last!(.finished([]))
        #expect(model.selection?.item == "甲" && model.pending != nil && !model.isEmptyResult && model.blocks.map(\.heading) == ["可能是", nil] && titles(model).isEmpty)
        #expect(height(model) == 16 + 28 + 50 * 2 && model.summary == "可能是 2 项" && model.group == nil && model.selected?.spokenDetail.hasPrefix("可能是，") == true)
        #expect(model.selected?.kind == "可能是" && model.selected?.spokenDetail.components(separatedBy: "可能是").count == 2)   // 走到这一行时念的是 kind，没有组名可念
        let texts = view(model).texts
        #expect(texts.contains("可能是") && !texts.contains("应用 2 项") && !texts.contains("没有结果"))
    }
    @Test func 命令或应用找到了就不画猜的_只有文件时画在最后_不抢选中() {
        let model = model()
        apps.update.last!(.finished([guess("猜")])); commands.update.last!(.finished([row("命")])); files.update.last!(.finished([])); other.update.last!(.finished([]))
        #expect(ids(model) == ["命"] && titles(model).isEmpty && model.selection?.item == "命")
        model.type("词二"); apps.update.last!(.finished([row("应"), guess("猜")])); answerNothing(except: "应用"); #expect(ids(model) == ["应"])
        model.type("词三"); apps.update.last!(.finished([guess("猜")])); commands.update.last!(.finished([])); other.update.last!(.finished([row("交", level: SearchModel.lastLevel)]))
        files.update.last!(.finished((0..<6).map { row("文\($0)", .files) } + [row("夹", .folders)]))
        #expect(ids(model) == ["夹", "文0", "文1", "文2", "文3", "all.files", "交", "猜"] && model.blocks.compactMap(\.heading) == ["文件夹", "文件", "可能是"] && model.selection?.item == "夹")
        #expect(model.summary == "文件夹 1 项，文件 6 项，可能是 1 项")
    }
    @Test func 已选中的猜的_文件与命令晚到也不变() {
        let model = model()
        apps.update.last!(.finished([guess("甲"), guess("乙")])); other.update.last!(.finished([]))
        model.move(1); model.move(1); #expect(model.selection?.item == "乙")   // 没答完不替他选，他自己可以选
        files.update.last!(.finished([row("文", .files)])); #expect(ids(model) == ["文", "甲", "乙"] && model.selection?.item == "乙" && model.pending != nil)
        commands.update.last!(.finished([row("命")])); #expect(ids(model) == ["命", "文", "甲", "乙"] && model.selection?.item == "乙" && model.pending != nil)
        // 默认选中的也一样：重查时命令多出一条，回车还是它。
        model.type("词二"); apps.update.last!(.finished([guess("甲"), guess("乙")])); answerNothing(except: "应用"); #expect(model.selection?.item == "甲")
        model.refresh(); commands.update.last!(.finished([row("命")]))
        #expect(ids(model).prefix(2) == ["命", "甲"] && model.selection?.item == "甲" && !ids(model).contains("乙"))
    }
    @Test func 猜的后来真找到了就回到应用一组_没有了就留在原位变灰() {
        let model = model()
        apps.update.last!(.partial([guess("甲"), guess("乙")])); model.move(1); model.move(1); #expect(model.selection?.item == "乙")
        apps.update.last!(.finished([row("乙")])); #expect(ids(model) == ["乙"] && model.blocks.first?.heading == "应用" && model.selected?.unavailable == nil)
        model.type("词二"); apps.update.last!(.partial([guess("甲"), guess("乙")])); model.move(1); model.move(1)
        apps.update.last!(.finished([guess("甲")])); #expect(ids(model) == ["甲", "乙"] && model.selected?.unavailable == "已失效，请重新选择" && model.blocks.compactMap(\.heading) == ["可能是"])
    }
    @Test func 只看应用时同样有_文件_文件夹_命令里没有() {
        let model = model(); model.choose(.apps); apps.update.last!(.finished([guess("猜")]))
        #expect(ids(model) == ["猜"] && model.blocks.map(\.heading) == ["可能是"] && model.selection?.item == "猜" && !model.isEmptyResult)
        let asked = apps.requests.count
        for category in [SearchMode.files, .folders, .commands] {
            model.choose(category); (category == .commands ? commands : files).update.last!(.finished([]))
            #expect(model.isEmptyResult && apps.requests.count == asked)
        }
    }

    // MARK: 排在文件夹与文件前面的来源（规格 phrases 第 3 节「排在哪」）

    /// 不归类、说了要排在文件前面的来源，如短语。
    private final class Leader: SearchSource {
        let descriptor: SearchSourceDescriptor
        private(set) var requests: [SearchRequest] = [], update: [(SearchBatch) -> Void] = []
        init(_ leadsFiles: Bool = true) { descriptor = SearchSourceDescriptor(id: "语", title: "语", order: 15, leadsFiles: leadsFiles) }
        func search(_ request: SearchRequest, target: ScreenTarget?, update: @escaping @MainActor (SearchBatch) -> Void) -> Task<Void, Never>? { requests.append(request); self.update.append(update); return nil }
        func answer(_ rows: SearchResult...) { update.last!(.finished(rows)) }
    }
    private func model(_ leader: Leader, _ modes: SearchModes = .everything, more: [any SearchSource] = []) -> SearchModel {
        let model = SearchModel(center: CommandRouter.stub(), sources: [commands, apps, files, other, leader] + more, modes: modes, images: SearchImages(icon: { _ in nil }, preview: { _ in nil }))
        model.open(); model.type("词")
        return model
    }
    @Test func 短语排在命令与应用后面_文件晚到不挪它_不写组名() throws {
        let folder = temporaryFolder(), board = NSPasteboard.withUniqueName(); defer { try? FileManager.default.removeItem(at: folder); board.releaseGlobally() }
        let web = Composition(defaults: try #require(UserDefaults(suiteName: folder.appending(path: "defaults").path)), dataFolder: folder, registrations: [], plugins: []).webSearch
        let leader = Leader(), model = model(leader, more: [WebSource(web)]); model.type("example.com")
        leader.answer(row("语二", level: 3), row("语一", level: 1)); #expect(ids(model) == ["语一", "语二", "open"])
        model.move(-1); #expect(model.selection?.item == "语二")
        other.update.last!(.finished([row("交")])); #expect(ids(model) == ["语一", "语二", "open", "交"])   // 交入的仍垫底
        files.update.last!(.finished([row("文", .files), row("夹", .folders)]))
        #expect(ids(model) == ["语一", "语二", "open", "夹", "文", "交"] && model.blocks.map(\.heading) == [nil, nil, nil, "文件夹", "文件", nil] && model.selection?.item == "语二")
        // 应用与命令晚到，排到它前面，不抢选中。
        apps.update.last!(.finished([row("应", level: 4)])); commands.update.last!(.finished([row("命", level: 2)]))
        #expect(ids(model) == ["命", "应", "语一", "语二", "open", "夹", "文", "交"] && titles(model) == [.commands, .apps, .folders, .files] && model.selection?.item == "语二" && !model.isLoading)
    }
    @Test func 与输入完全相同的短语排到最前_回车就是它_算式仍在它前面() {
        let leader = Leader(), model = model(leader)
        commands.update.last!(.finished([row("命", level: 1)])); model.move(1); #expect(model.selection?.item == "命")
        leader.answer(row("语"), row("语二", level: 4)); apps.update.last!(.finished([row("应", level: 2)]))
        #expect(ids(model) == ["语", "语二", "命", "应"] && model.blocks.map(\.heading) == [nil, nil, "命令", "应用"] && model.selection?.item == "命")   // 选中的不被晚到的抢走
        // 一起答的，默认选中的就是它。
        model.type("词二"); leader.update.last!(.partial([row("语")])); for source in [apps, commands] { source.update.last!(.finished([row("别的", level: 1)])) }
        #expect(ids(model) == ["语", "别的", "别的"] && model.selection?.source == "语")
        let second = Leader(), math = self.model(second, more: [MathSource { .withUniqueName() }]); math.type("1+1"); second.answer(row("语"))
        #expect(math.rows.map(\.isAnswer) == [true, false] && math.rows.last?.id.source == "语")
    }
    @Test func 应用或命令也完全相同_或短语不是完全相同_就照常排在后面() {
        for (rival, name) in [(apps, "应"), (commands, "命")] {
            let leader = Leader(), model = model(leader)
            leader.answer(row("语")); #expect(model.selection?.item == "语")
            rival.update.last!(.finished([row("像", level: 3)])); #expect(ids(model) == ["语", "像"])
            rival.update.last!(.finished([row("像", level: 3), row(name)]))   // 晚到的也完全相同：次序变，选中的不变
            #expect(ids(model) == [name, "像", "语"] && model.selection?.item == "语")
        }
        let leader = Leader(), model = model(leader)
        leader.answer(row("语", level: 1)); apps.update.last!(.finished([row("应", level: 4)])); #expect(ids(model) == ["应", "语"])
        // 猜的应用不算命中；文件完全相同也不影响短语。
        model.type("词二"); apps.update.last!(.finished([guess("猜")])); files.update.last!(.finished([row("文", .files)])); leader.answer(row("语", level: 0))
        #expect(ids(model) == ["语", "文", "猜"])
    }
    @Test func 选中的短语没有了_留在原位变灰() {
        let leader = Leader(), model = model(leader)
        for source in [commands, apps, other] { source.update.last!(.finished([])) }
        leader.answer(row("语一", level: 1), row("语二", level: 1)); files.update.last!(.finished([row("文", .files)]))
        model.select(.init(source: "语", item: "语一")); leader.answer(row("语二", level: 1))
        #expect(ids(model) == ["语一", "语二", "文"] && model.selected?.unavailable == "已失效，请重新选择" && model.pending == nil)
    }
    @Test func 没说要排在文件前面的_次序与以前一样() {
        let leader = Leader(false), model = model(leader)
        leader.answer(row("语")); apps.update.last!(.finished([row("应", level: 3)])); files.update.last!(.finished([row("文", .files, level: 4)])); commands.update.last!(.finished([])); other.update.last!(.finished([row("交", level: 1)]))
        #expect(ids(model) == ["应", "文", "语", "交"] && titles(model) == [.apps, .files])
        // 只看几类的模式里仍算垫底：应用没答完不先选中它。
        let narrow = Leader(false), single = self.model(narrow, .of(["apps"])); narrow.answer(row("语")); #expect(ids(single) == ["语"] && single.selection == nil)
    }
    /// 开头相同、末尾不同的两段：省略末尾时画出来一样，省略开头时不一样。
    @Test func 第二行省略哪一头_短语留开头_文件的路径留末尾() throws {
        func image(_ tail: String, _ keepsStart: Bool) throws -> Data {
            let leader = Leader(), model = model(leader); var long = row("语"); long.subtitle = String(repeating: "Sample Road 虚构市样例路 ", count: 9) + tail; long.subtitleKeepsStart = keepsStart
            leader.answer(long); for source in [commands, apps, files, other] { source.update.last!(.finished([])) }
            let shown = view(model), image = try #require(shown.view.bitmapImageRepForCachingDisplay(in: shown.view.bounds)); shown.view.cacheDisplay(in: shown.view.bounds, to: image)
            return try #require(image.representation(using: .png, properties: [:]))
        }
        #expect(try image("甲乙丙", true) == image("子丑寅", true))
        #expect(try image("甲乙丙", false) != image("子丑寅", false))
    }

    func view(_ model: SearchModel, _ run: @escaping (SearchResult.Action) -> Void = { _ in }) -> Offstage {
        Offstage(SearchView(model: model, field: NSTextField()) {} run: { run($0) }, width: SearchLayout.width, height: SearchLayout.height(of: model))
    }
    @Test func 选目录的卡能勾_三个按钮都在_高度照实算() async throws {
        let model = model()
        var isOn = true, ran: [String] = []
        func card(_ text: String) -> SearchBatch {
            func button(_ title: String) -> SearchResult.Action { .init(id: title, title: title, symbol: "folder", effect: .run {}) }
            return SearchBatch(items: [], isFinal: true, notices: [SearchNotice(id: "first", text: text, button: button("开始"), category: .files,
                options: [SearchControl(id: "desktop", title: "桌面", isOn: isOn) { isOn.toggle() }, SearchControl(id: "documents", title: "文稿", isOn: true) {}, SearchControl(id: "downloads", title: "下载", isOn: true) {}],
                moreButtons: [button("不用"), button("选其他…")])])
        }
        for source in [commands, other] { source.update.last!(.finished([])) }
        var app = row("应"); app.subtitle = "应用程序"
        apps.update.last!(.finished([app])); files.update.last!(card("选几个文件夹，就能按名称找文件\n只记文件名，不记正文。开发缓存会自动略过。会收录 Spotlight 里排除的位置。"))
        #expect(height(model) == 16 + 28 + 50 + 28 + 148 + 4 && !model.isEmptyResult)   // 画板 SearchSetup：卡高 148
        let shown = view(model) { ran.append($0.id) }
        for title in ["不用", "选其他…", "开始"] { try #require(shown.labeled(title)).press() }
        #expect(ran == ["不用", "选其他…", "开始"])
        let box = try #require(shown.labeled("桌面")), asked = files.requests.count
        #expect((box.value as? Int) == 1); box.press()
        #expect(await eventually { !isOn } && files.requests.count == asked + 1 && commands.requests.count == 2)
        files.update.last!(card("选几个文件夹\n" + String(repeating: "说明很长，要折行。", count: 9)))
        #expect(height(model) == 16 + 28 + 50 + 28 + 148 + 4 + 17)
        #expect(await eventually { (shown.labeled("桌面")?.value as? Int) == 0 })
    }
    @Test func 勾选项放不下就换行_长名字折行不截_高度与画出来一致() throws {
        let long = String(repeating: "很长的外接盘名字", count: 3), endless = String(repeating: "一整行也放不下的盘", count: 12)
        let names = ["整个个人文件夹", "桌面", "文稿", "下载", "iCloud 云盘", "归档盘", long + "甲", long + "乙", endless]
        func act(_ id: String) -> SearchResult.Action { .init(id: id, title: id, symbol: "folder", effect: .run {}) }
        for count in [1, 6, 8, 9] {
            let model = model(), options = names.prefix(count).map { SearchControl(id: $0, title: $0, isOn: true) {} }
            for source in [commands, apps, other] { source.update.last!(.finished([])) }
            files.update.last!(SearchBatch(items: [], isFinal: true, notices: [SearchNotice(id: "卡", text: "选几个文件夹\n说明", button: act("开始"), category: .files, options: Array(options), moreButtons: [act("不用"), act("选其他…")])]))
            let shown = view(model), inner = SearchLayout.width - 16 - (SearchLayout.padding + SearchLayout.cardPadding) * 2, rows = SearchLayout.optionRows(Array(options), in: inner)
            #expect(rows.flatMap(\.options).map(\.title) == Array(names.prefix(count)) && rows.count == [1: 1, 6: 1, 8: 3, 9: 4][count], "\(rows.map { $0.options.count })")
            let boxes = try rows.map { row in try row.options.map { try #require(shown.labeled($0.title)).frame } }
            for (row, frames) in zip(rows, boxes) { for frame in frames { #expect(frame.maxX <= SearchLayout.width - SearchLayout.padding - SearchLayout.cardPadding && frame.height <= row.height + 2, "\(frame) \(row.height)") } }
            for (upper, lower) in zip(boxes, boxes.dropFirst()) { #expect(upper.map(\.maxY).max()! <= lower.map(\.minY).min()!) }
            let start = try #require(shown.labeled("开始")).frame, last = try #require(boxes.last?.first)
            #expect(start.minY > last.maxY && start.maxY <= SearchLayout.height(of: model) - (SearchLayout.hasFooter(model) ? SearchLayout.footer : 0), "\(start)")
        }
    }
    @Test func 没有结果写来源给的话_高度跟着行数() {
        let model = model()
        for source in [commands, apps, other] { source.update.last!(.finished([])) }
        files.update.last!(.finished([])); #expect(model.emptyText == "没有结果" && SearchLayout.height(of: model) == 60 + 116 && view(model).texts.contains("清除输入"))
        files.update.last!(SearchBatch(items: [], isFinal: true, emptyActions: [.init(id: "x", title: "换个目录…", symbol: "folder", effect: .run {})], emptyText: "没有结果\n查了：工作、个人\n没查：隐藏文件夹、开发缓存"))
        #expect(model.isEmptyResult && SearchLayout.content(of: model) == 176)
        let texts = view(model).texts
        #expect(texts.contains("查了：工作、个人\n没查：隐藏文件夹、开发缓存") && texts.contains("换个目录…") && !texts.contains("清除输入"))
        model.clear(); model.choose(.files); files.update.last!(SearchBatch(items: [], isFinal: true, emptyText: "输入文件名"))
        #expect(model.isEmptyResult && !view(model).texts.contains("清除输入"))   // 没有可清除的
    }
    @Test func 模式能点_组名是标题_总数念得出() async throws {
        let model = model()
        for source in [commands, apps, other] { source.update.last!(.finished([row(source.descriptor.id)])) }
        files.update.last!(.finished((0..<5).map { row("文\($0)", .files) }))
        let shown = view(model), texts = shown.texts
        #expect(["全部", "文件夹", "应用"].allSatisfy(texts.contains) && shown.labeled("全部文件")?.value as? String == "5 项")
        let tabs = shown.elements.filter { $0.role == "AXButton" && ["全部", "应用", "文件夹", "文件", "命令"].contains($0.label) }
        #expect(tabs.count == 5 && tabs.allSatisfy { $0.help == "Tab 换模式" })
        try #require(shown.labeled("文件夹")).press(); #expect(await eventually { model.mode == .folders })
    }
    @Test func 路径的前几段与叉能点_行尾的箭头只给能进的画() async throws {
        let model = model()
        for source in [commands, apps, other] { source.update.last!(.finished([])) }
        func token(_ name: String, _ trail: [SearchToken]? = nil) -> SearchToken { SearchToken(id: name, source: "文件", title: name, symbol: "folder", value: "at:\(name)", trail: trail) }
        var folder = row("夹", .folders); folder.enter = token("合同", [token("个人"), token("工作")])
        var gone = folder; gone.id = "没了"; gone.title = "没了"; gone.unavailable = "文件夹不在了"
        files.update.last!(.finished([row("文", .folders), folder, gone]))
        let list = view(model); #expect(!list.texts.contains("所在文件夹") && !list.texts.contains { $0.hasPrefix("进入") })   // 一行念成一个，箭头不单独念
        func actions(_ name: String) -> [String]? { list.labeled(name)?.actions.map(\.name) }
        #expect(actions("标题文") == ["拷贝路径"] && actions("标题夹") == ["进入「标题夹」⌘↓", "拷贝路径"] && actions("没了") == [])
        // 箭头画在行尾这一小块里：不能进的、失效的那里什么也没有。
        func isDrawn(_ name: String) throws -> Bool {
            let row = try #require(list.labeled(name)).frame, area = CGRect(x: row.maxX - 28, y: row.minY + 8, width: 18, height: row.height - 16), whole = list.view.bounds
            let image = try #require(list.view.bitmapImageRepForCachingDisplay(in: whole)); list.view.cacheDisplay(in: whole, to: image)
            let scale = CGFloat(image.pixelsWide) / whole.width, xs = Int(area.minX * scale)..<Int(area.maxX * scale), ys = Int(area.minY * scale)..<Int(area.maxY * scale)
            return Set(ys.flatMap { y in xs.map { x in image.colorAt(x: x, y: y)?.description } }).count > 1
        }
        for (name, drawn) in [("标题文", false), ("标题夹", true), ("没了", false)] { #expect(try isDrawn(name) == drawn, "\(name)") }
        let enter = try #require(list.labeled("标题夹")?.actions.first?.handler)
        #expect(enter() && model.place?.title == "合同" && model.leave())
        // 点的那一行已经不在了，不能进现在选中的那个。
        var other = folder; other.id = "别的"; files.update.last!(.finished([other])); #expect(model.selection?.item == "别的")
        _ = enter(); #expect(model.place == nil)
        model.enter()
        let shown = view(model); #expect(["回到「个人」", "回到「工作」", "合同", "回到进入前的搜索"].allSatisfy(shown.texts.contains) && !shown.texts.contains("回到「合同」"))
        try #require(shown.labeled("回到「个人」")).press(); #expect(await eventually { model.place?.title == "个人" && model.place?.trail == [] })
        try #require(view(model).labeled("回到进入前的搜索")).press(); #expect(await eventually { model.place == nil && model.query == "词" })
    }
    @Test func 从文件夹出来_模式与来源收到的类别都恢复() {
        let model = model(); var folder = row("夹", .folders); folder.enter = place
        model.choose(.folders); files.update.last!(.finished([folder])); model.enter(); #expect(!model.showsModes && files.requests.last?.isAll == true)
        #expect(model.leave() && model.mode == .folders && files.requests.last?.category == .folders && model.query == "词")
    }
    @Test func 带着标签时_没有来源答得了的模式不列() {
        let files = ManualSource("文件", order: 20, understandsTokens: true, categories: [.apps, .folders, .files])
        let model = SearchModel(center: CommandRouter.stub(), sources: [commands, apps, files]); model.open(); model.type("词")
        #expect(model.modes == [.all, .apps, .folders, .files, .commands])
        // 文件来源的应用是文件夹里的，不在里面时不问它，也不算进条数。
        let asked = files.requests.count
        model.choose(.apps); #expect(files.requests.count == asked && apps.requests.last?.category == .apps)
        model.choose(.all)
        var folder = row("夹", .folders); folder.enter = place
        files.update.last!(.finished([folder])); commands.update.last!(.finished([])); apps.update.last!(.finished([]))
        model.select(.init(source: "文件", item: "夹")); model.enter()
        #expect(model.place?.title == "合同" && !model.showsModes && !model.step(1) && files.requests.last?.isAll == true)   // 里面列全部，不按模式筛
        #expect(model.leave() && model.mode == .all && model.modes.count == 5)
        // 别的标签：连应用也答不了。
        model.rewrite("", [SearchToken(id: "2", source: "文件", title: "种类", symbol: "tag", value: "kind:pdf")])
        #expect(model.modes == [.all, .folders, .files])
    }
    @Test func 选着命令进了文件夹_出来还是命令() {
        let model = model(); model.choose(.commands)
        var folder = row("夹"); folder.enter = place
        commands.update.last!(.finished([folder])); model.enter()
        #expect(model.place?.title == "合同" && !model.showsModes)
        #expect(model.leave() && model.mode == .commands && commands.requests.last?.category == .commands)
    }
    @Test func 选中的滚进来_一组的第一行连组名一起露出来() async throws {
        func find(_ view: NSView) -> NSScrollView? { view as? NSScrollView ?? view.subviews.lazy.compactMap(find).first }
        let model = model()
        commands.update.last!(.finished((0..<4).map { row("命\($0)") })); apps.update.last!(.finished((0..<4).map { row("应\($0)") })); other.update.last!(.finished([]))
        files.update.last!(.finished((0..<4).map { row("文\($0)", .files) }))
        let shown = view(model), clip = try #require(find(shown.view)).contentView
        /// 等到这一段都露出来。纵坐标从第一个组名算起。
        func isShown(_ top: CGFloat, _ bottom: CGFloat) async -> Bool {
            await eventually { shown.view.layoutSubtreeIfNeeded(); return clip.documentVisibleRect.minY <= top && clip.documentVisibleRect.maxY >= bottom }
        }
        #expect(await isShown(0, 204))
        model.select(model.rows[11].id); #expect(await isShown(568, 612), "\(clip.documentVisibleRect)")
        model.select(model.rows[4].id); #expect(await isShown(204, 276), "\(clip.documentVisibleRect)")   // 组名 28，行 44
        model.select(model.rows[0].id); #expect(await isShown(0, 72), "\(clip.documentVisibleRect)")
    }
}

/// 真实面板加真实按键事件。
@MainActor @Suite(.serialized, .ownsScreen) struct 搜索面板 {
    let shell = RecordingShell()
    func make() -> SearchPanel {
        let center = Composition(shell: shell, defaults: .fresh, permissions: NoPermissions(), plugins: []).center
        return SearchPanel(center: center, sources: [CommandSource(center: center, shortcut: { _ in nil })])
    }
    func editor(_ panel: SearchPanel) throws -> NSTextView { try #require(panel.field.currentEditor() as? NSTextView) }
    func type(_ text: String, in panel: SearchPanel) throws { try editor(panel).insertText(text, replacementRange: NSRange(location: NSNotFound, length: 0)) }

    @Test func 只用键盘_唤起_筛选_执行退出() async throws {
        let panel = make(); defer { panel.dismiss() }
        panel.present()
        let editor = try editor(panel)
        #expect(panel.isKeyWindow && panel.firstResponder === editor)   // 唤起即可输入
        #expect(panel.field.accessibilityLabel() == "搜索" && panel.title == "搜索" && panel.field.placeholderAttributedString?.string == "搜索")
        #expect(panel.model.rows.map(\.item.title) == ["设置…", "管理功能…", "首次设置…", "深色", "浅色", "外观跟随系统", "更换主题…", "检查更新", "关于 Popdo", "退出"])
        try type("tc", in: panel)
        #expect(panel.model.rows.map(\.item.title) == ["退出"])                       // 拼音首字母
        press(36, "\r", in: panel)
        #expect(!panel.isVisible)
        #expect(await eventually { shell.calls == ["quit"] })
    }

    @Test func 方向键移动_CmdK展开_Esc逐层返回() async throws {
        let panel = make(); defer { panel.dismiss() }
        panel.present()
        press(125, "\u{F701}", in: panel); press(125, "\u{F701}", in: panel); press(126, "\u{F700}", in: panel)
        #expect(panel.model.selected?.item.title == "管理功能…")
        let rows = panel.model.rows.map(\.id), selection = panel.model.selection
        press(40, "k", .command, in: panel); #expect(panel.model.actionIndex == 0)
        #expect(panel.model.rows.map(\.id) == rows && panel.model.selection == selection)   // 列表留在原处
        press(53, "\u{1B}", in: panel); #expect(panel.isVisible && panel.model.actionIndex == nil)
        press(53, "\u{1B}", in: panel); #expect(!panel.isVisible)
        #expect(shell.calls.isEmpty)                                      // 收起不执行任何操作
        panel.present(); #expect(panel.field.stringValue.isEmpty && panel.model.selected?.item.title == "设置…")
        press(40, "k", .command, in: panel); press(36, "\r", in: panel)
        #expect(await eventually { shell.calls == ["settings"] })
    }

    @Test func 打开期间可用性变化就重查_收起后不再查() {
        let center = Composition(shell: shell, defaults: .fresh, permissions: NoPermissions(), plugins: []).center, source = ManualSource("a")
        let panel = SearchPanel(center: center, sources: [source]); defer { panel.dismiss() }
        center.changes.send(); #expect(source.asked.isEmpty)
        panel.present(); #expect(source.asked.count == 1)
        center.changes.send(); #expect(source.asked.count == 2)
        panel.dismiss(); center.changes.send(); #expect(source.asked.count == 2)
    }

    @Test func 输入法组词时按键交给输入法() throws {
        let panel = make(); defer { panel.dismiss() }
        panel.present()
        let editor = try editor(panel)
        editor.setMarkedText("tui", selectedRange: NSRange(location: 3, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(editor.hasMarkedText())
        for selector in [#selector(NSResponder.insertNewline(_:)), #selector(NSResponder.cancelOperation(_:)), #selector(NSResponder.moveDown(_:))] {
            #expect(!panel.control(panel.field, textView: editor, doCommandBy: selector))
        }
        press(40, "k", .command, in: panel)
        #expect(panel.isVisible && panel.model.actionIndex == nil && shell.calls.isEmpty)
        editor.insertText("退出", replacementRange: editor.markedRange())
        #expect(panel.control(panel.field, textView: editor, doCommandBy: #selector(NSResponder.moveDown(_:))))
    }

    @Test func 零命中可清除_失去焦点即收起() throws {
        let panel = make(); defer { panel.dismiss() }
        panel.present()
        try type("不存在的命令", in: panel)
        #expect(panel.model.isEmptyResult && panel.model.pending == nil)
        press(36, "\r", in: panel)                                          // 没有可执行的行，回车按「清除输入」
        #expect(panel.isVisible && panel.model.query.isEmpty && panel.field.stringValue.isEmpty && !panel.model.rows.isEmpty)
        panel.closesOnResignKey = false; panel.resignKey(); #expect(panel.isVisible)
        panel.closesOnResignKey = true; panel.resignKey()
        #expect(!panel.isVisible && panel.model.phases.isEmpty)
        NSApp.mainMenu = MainMenu.make()
        panel.present(); press(13, "w", .command, in: panel)
        #expect(!panel.isVisible)
    }

    /// 授权窗之类拿走键盘，列完要能接着按键。
    @Test func 等文件夹列出时别的窗口拿走键盘_列完回到面板() async throws {
        let source = ManualSource("文件", understandsTokens: true), panel = open(source); defer { panel.dismiss() }
        let other = SearchPanel(center: CommandRouter.stub(), sources: []); other.closesOnResignKey = false; defer { other.dismiss() }
        panel.model.rewrite("报价", [SearchToken(id: "1", source: "文件", title: "文稿", symbol: "folder", value: "at:/文稿", trail: [])])
        let caret = NSRange(location: 1, length: 0); panel.field.currentEditor()?.selectedRange = caret
        other.present(); #expect(await eventually { other.isKeyWindow && !panel.isKeyWindow } && panel.isVisible)
        source.update.last!(.finished([item("1")])); #expect(await eventually { panel.isKeyWindow } && panel.field.stringValue == "报价" && panel.field.currentEditor()?.selectedRange == caret)
        press(53, "\u{1B}", in: panel); #expect(panel.isVisible && panel.model.place == nil)
        press(53, "\u{1B}", in: panel); #expect(!panel.isVisible)
    }

    // MARK: 高度随内容变

    func open(_ sources: any SearchSource...) -> SearchPanel {
        let panel = SearchPanel(center: Composition(shell: shell, defaults: .fresh, permissions: NoPermissions(), plugins: []).center, sources: sources)
        panel.present()
        return panel
    }
    /// 输入行以下的高度。取整数，算式长了类型推断才不会把两边当成不同的类型。
    func height(_ panel: SearchPanel) -> Int { Int(panel.frame.height) - 60 }
    /// 单个动作，底栏因此是空的。
    func plain(_ id: String) -> SearchResult { var item = item(id); item.actions.removeLast(); return item }

    @Test func 结果从1条到11条再到0条_顶边不动_到上限就滚动() throws {
        let source = ManualSource("a"), panel = open(source); defer { panel.dismiss() }
        let top = panel.frame.maxY, left = panel.frame.minX
        #expect(panel.frame.height == 60)                                 // 第一批结果没到，只有输入行
        func check(_ count: Int, _ height: CGFloat, _ line: SourceLocation = #_sourceLocation) {
            source.update.last!(.finished((0..<count).map { plain("\($0)") }))
            #expect(panel.frame == CGRect(x: left, y: top - height, width: 680, height: height), sourceLocation: line)
        }
        check(1, 60 + 16 + 44); check(8, 60 + 368); check(11, 60 + 368)
        try type("无", in: panel); #expect(panel.frame.height == 428); check(0, 60 + 116)
        #expect(panel.model.isEmptyResult && !SearchLayout.hasFooter(panel.model))
        check(2, 60 + 16 + 88)
        try type("词", in: panel)
        #expect(panel.model.rows.isEmpty && panel.frame.height == 164)    // 换词后先保持原高
        check(3, 60 + 16 + 132)
    }

    @Test func 双行更高_预览由条目声明_命令有输入时也没有() throws {
        let source = ManualSource("a"), panel = open(source); defer { panel.dismiss() }
        var file = plain("1"); file.subtitle = "工作目录"
        source.update[0](.finished([plain("0"), file])); #expect(height(panel) == 16 + 44 + 50)
        let commands = make(); defer { commands.dismiss() }
        commands.present(); try type("设置", in: commands)
        let item = try #require(commands.model.selected?.item)
        #expect(item.preview == nil && item.subtitle == nil && item.accessories.isEmpty && !item.isDimmed && item.unavailable == nil)
        #expect(commands.model.selected?.isAmbiguous == false && commands.model.selected?.spokenDetail == "来源 Popdo，也叫 设置、打开设置、偏好设置")
    }

    @Test func 动作多于一个才有底栏_CmdK展开后列表与选中行不变() {
        let source = ManualSource("a"), panel = open(source); defer { panel.dismiss() }
        source.update[0](.finished([plain("1"), item("2")]))
        #expect(!panel.model.hasMoreActions && height(panel) == 16 + 88)
        panel.model.move(1); #expect(panel.model.hasMoreActions && height(panel) == 16 + 88 + 38)
        let rows = panel.model.rows.map(\.id), selection = panel.model.selection, top = panel.frame.maxY
        press(40, "k", .command, in: panel)
        #expect(panel.model.isActionsOpen && panel.model.rows.map(\.id) == rows && panel.model.selection == selection && panel.frame.maxY == top)
        #expect(height(panel) == 8 + 44 + 13 + 68 + 8 + 38)     // 浮层放得下
        panel.model.select(rows[1]); #expect(!panel.model.isActionsOpen && panel.model.selection == rows[1])   // 点列表即收起
        press(40, "k", .command, in: panel); panel.model.select(rows[0])
        #expect(!panel.model.isActionsOpen && panel.model.selection == rows[0] && height(panel) == 16 + 88)
    }

    @Test func 重查时底栏一出现就改高_当场回来的不闪() throws {
        let source = ManualSource("a"), panel = open(source); defer { panel.dismiss() }
        let top = panel.frame.maxY
        source.update[0](.finished([plain("1")])); #expect(height(panel) == 60)
        panel.model.refresh()                                             // 结果留着，底栏写「正在查」
        #expect(panel.model.status == "正在查a" && height(panel) == 60 + 38 && panel.frame.height == SearchLayout.height(of: panel.model) && panel.frame.maxY == top)
        source.update[1](.finished([plain("1")])); #expect(height(panel) == 60)

        let commands = make(); defer { commands.dismiss() }
        commands.present()
        let fit = commands.model.onChange, before = commands.frame.height
        var heights: Set<CGFloat> = []
        commands.model.onChange = { fit(); heights.insert(commands.frame.height) }
        commands.model.refresh(); #expect(heights == [before])
    }

    @Test func 动作失效后重新选一个_底栏消失就改高() {
        let source = ManualSource("a"), panel = open(source); defer { panel.dismiss() }
        let reselect: [() -> Void] = [{ press(125, "\u{F701}", in: panel) }, { panel.model.selectAction("open") }]
        for select in reselect {
            source.update.last!(.finished([item("1")]))
            panel.model.toggleActions(); panel.model.move(1); panel.model.refresh()
            source.update.last!(.finished([plain("1")]))                  // 选中的那个动作没有了
            #expect(panel.model.unavailable != nil && height(panel) == 8 + 44 + 13 + 40 + 8 + 38)
            select()
            #expect(panel.model.pending != nil && panel.model.status == nil && height(panel) == 8 + 44 + 13 + 40 + 8)
            #expect(panel.frame.height == SearchLayout.height(of: panel.model))
            _ = panel.model.back(); panel.model.refresh()
        }
    }

    @Test func 来源失败的提示条在末尾_重试只重查它_其他结果保留() {
        let a = ManualSource("a"), b = ManualSource("b"), panel = open(a, b); defer { panel.dismiss() }
        #expect(panel.field.placeholderAttributedString?.string == "搜索")
        a.update[0](.finished([plain("1")])); #expect(panel.model.status == "正在查b" && height(panel) == 60 + 38)
        b.update[0](.failed(.failed(.internalError, "磁盘未连接")))
        #expect(panel.model.strips.map(\.source.id) == ["b"] && panel.model.status == nil && height(panel) == 60 + 48)
        panel.model.retry("b")
        #expect(a.asked.count == 1 && b.asked.count == 2 && panel.model.strips.isEmpty && panel.model.rows.count == 1)
        b.update[1](.finished([plain("1")]))
        #expect(panel.model.rows.map(\.isAmbiguous) == [true, true] && height(panel) == 16 + 88)     // 重名才写来源
    }

    @Test func 不能执行的条目可以选中_底栏说明原因_未开启的回车去开启() async {
        let source = ManualSource("a"), panel = open(source); defer { panel.dismiss() }
        var gone = plain("1"), off = plain("2"), opened = 0
        gone.actions = []; gone.unavailable = "应用已移走"
        off.isDimmed = true; off.accessories = [.button("去开启")]; off.actions = [.init(id: "enable", title: "去开启", symbol: "switch.2") { opened += 1 }]
        source.update[0](.finished([gone, off]))
        #expect(panel.model.selected?.id.item == "1" && panel.model.pending == nil && panel.model.status == "应用已移走")
        press(36, "\r", in: panel); #expect(panel.isVisible)
        press(125, "\u{F701}", in: panel); #expect(panel.model.status == nil && panel.model.selected?.spokenDetail == "来源 测试，去开启")
        press(36, "\r", in: panel); #expect(!panel.isVisible)
        #expect(await eventually { opened == 1 })
    }

    @Test func 没有来源时占位是搜索_只有输入行() {
        let panel = open(); defer { panel.dismiss() }
        #expect(panel.field.placeholderAttributedString?.string == "搜索" && panel.frame.height == 60 && !panel.model.isEmptyResult)
    }

    @Test func QuickLook不抢键盘_随选中行换_随面板收起() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true); defer { try? FileManager.default.removeItem(at: folder) }
        let files = try ["1", "2"].map { name in let file = folder.appending(path: "\(name).txt"); try Data(name.utf8).write(to: file); return file }
        let source = ManualSource("a"), panel = open(source); defer { panel.dismiss() }
        source.update[0](.finished(files.map { var row = item($0.lastPathComponent); row.quickLook = $0; return row }))
        func shown() -> [String] { NSApp.windows.filter { $0 is QuickLookPanel && $0.isVisible }.map(\.title) }
        press(16, "y", .command, in: panel); #expect(shown() == ["1.txt"] && panel.isKeyWindow && panel.isVisible)
        press(125, "\u{F701}", in: panel); #expect(shown() == ["2.txt"])
        press(49, " ", in: panel); #expect(shown().isEmpty && panel.isVisible && panel.field.stringValue.isEmpty)
        press(16, "y", .command, in: panel); panel.dismiss(); #expect(shown().isEmpty)
    }

    @Test func 改高时不打断输入法() throws {
        let source = ManualSource("a"), panel = open(source); defer { panel.dismiss() }
        let editor = try editor(panel)
        editor.setMarkedText("tui", selectedRange: NSRange(location: 3, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        for count in [5, 0, 1] {
            source.update.last!(.finished((0..<count).map { item("\($0)") })); panel.contentView?.layoutSubtreeIfNeeded()
            #expect(panel.firstResponder === editor && editor.hasMarkedText() && editor.string == "tui")
        }
    }

    @Test func 超过8行时选中行总看得见() async throws {
        func find(_ view: NSView) -> NSScrollView? { view as? NSScrollView ?? view.subviews.lazy.compactMap(find).first }
        let source = ManualSource("a"), panel = open(source); defer { panel.dismiss() }
        try await Task.sleep(for: .milliseconds(100))                     // 结果晚到：那时面板只有输入行高
        func shown(_ rows: ClosedRange<CGFloat>) async throws {
            try await Task.sleep(for: .milliseconds(200))
            let visible = try #require(panel.contentView.flatMap(find)).contentView.documentVisibleRect
            #expect(visible.minY <= rows.lowerBound * 44 && visible.maxY >= rows.upperBound * 44, "\(visible)")
        }
        source.update[0](.finished((0..<11).map { item("\($0)") })); try await shown(0...8)
        panel.model.select(panel.model.rows[10].id); try await shown(3...11)
        panel.model.select(panel.model.rows[0].id); try await shown(0...8)
        panel.model.type("词"); source.update[1](.finished([item("0")])); try await shown(0...1)
        panel.model.type(""); source.update[2](.finished((0..<11).map { item("\($0)") })); try await shown(0...8)
    }

    /// 真实鼠标事件，坐标从面板左上角算起。
    func click(_ x: CGFloat, _ y: CGFloat, count: Int = 1, in panel: SearchPanel) async {
        panel.contentView?.layoutSubtreeIfNeeded()
        try? await Task.sleep(for: .milliseconds(100))                    // SwiftUI 下一轮才换上新内容的点击区域
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            NSApp.postEvent(NSEvent.mouseEvent(with: type, location: CGPoint(x: x, y: panel.frame.height - y), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                               windowNumber: panel.windowNumber, context: nil, eventNumber: 0, clickCount: count, pressure: 1)!, atStart: true)
            // 从队列里取出来的才算当前事件，界面靠它认连点。
            if let event = NSApp.nextEvent(matching: .init(type: type), until: .distantPast, inMode: .default, dequeue: true) { NSApp.sendEvent(event) }
        }
    }

    @Test func 鼠标点重试_点列表收起动作层_点清除输入_输入框不丢键盘() async throws {
        let source = ManualSource("a"), panel = open(source); defer { panel.dismiss() }
        let editor = try editor(panel)
        source.update[0](.partial([item("1"), item("2")])); source.update[0](.failed(.stale))
        await click(630, 60 + 8 + 88 + 4 + 22, in: panel)
        #expect(await eventually { source.asked.count == 2 })
        source.update[1](.finished([item("1"), item("2")]))
        panel.model.toggleActions(); await click(100, 60 + 8 + 44 + 22, in: panel)
        #expect(await eventually { !panel.model.isActionsOpen && panel.model.selection?.item == "2" })
        try await Task.sleep(for: .seconds(NSEvent.doubleClickInterval))  // 否则被当成双击的第二下
        panel.model.toggleActions(); await click(100, 60 + 8 + 88 + 15, in: panel)     // 列表下方的空白
        #expect(await eventually { !panel.model.isActionsOpen } && panel.model.selection?.item == "2")
        try type("无", in: panel); source.update[2](.finished([]))
        await click(340, 60 + 77, in: panel)
        #expect(await eventually { source.asked.last == "" } && panel.field.stringValue.isEmpty && panel.firstResponder === editor && panel.isKeyWindow)
    }
    @Test func 点行尾的箭头进入_双击的第二下不执行也不再进一层() async throws {
        let source = ManualSource("a", understandsTokens: true), panel = open(source); defer { panel.dismiss() }
        let editor = try editor(panel)
        var ran: [String] = [], row = item("夹") { ran.append("夹") }
        row.enter = SearchToken(id: "1", source: "a", title: "合同", symbol: "folder", value: "at:/合同", trail: [])
        var inner = row; inner.id = "里2"; inner.enter?.title = "里层"; inner.enter?.value = "at:/合同/里层"
        source.update[0](.finished([item("1") { ran.append("1") }, row]))
        await click(653, 60 + 8 + 44 + 22, in: panel)
        #expect(await eventually { panel.model.place?.title == "合同" } && source.requests.last?.tokens.map(\.value) == ["at:/合同"])
        source.update.last!(.finished([item("里1") { ran.append("里1") }, inner]))
        await click(653, 60 + 8 + 44 + 22, count: 2, in: panel)
        try await Task.sleep(for: .milliseconds(50)); #expect(ran.isEmpty && panel.model.place?.title == "合同" && panel.isVisible && panel.firstResponder === editor)
    }
    @Test func 点底栏进入_双击的第二下不回上一级_也不再进一层() async throws {
        let source = ManualSource("a", understandsTokens: true), panel = open(source); defer { panel.dismiss() }
        func folder(_ name: String, in trail: String...) -> SearchResult {
            func token(_ name: String) -> SearchToken { SearchToken(id: name, source: "a", title: name, symbol: "folder", value: "at:\(name)") }
            var row = item(name); row.enter = token(name); row.enter?.trail = trail.map(token)
            return row
        }
        func click(_ count: Int) async throws { await self.click(510, panel.frame.height - 19, count: count, in: panel); try await Task.sleep(for: .milliseconds(50)) }   // 「⌘↓ 进入」与「⌘↑ 上一级」都盖着这一点
        let model = panel.model
        for offset in [0, 1] {                                              // 进入后选中的不能再进，与能再进
            source.update.last!(.finished([folder("合同", in: "个人")])); try await click(1); #expect(model.place?.title == "合同")
            source.update.last!(.finished([item("文"), folder("里层", in: "个人", "合同")])); model.move(offset); try await click(2); #expect(model.place?.title == "合同")
            model.move(-offset); try await click(1); #expect(model.place?.title == "个人")
            source.update.last!(.finished([folder("合同", in: "个人")])); try await click(2); #expect(model.place?.title == "个人" && panel.isVisible)
            model.leave()
        }
    }
}
