import AppKit
import AppWords
import Contracts
import Look
import SwiftUI

/// 面板各部分的尺寸。视图照它画，面板照它算高度，两边必须一致。
@MainActor enum SearchLayout {
    static let width: CGFloat = 680, input: CGFloat = 60, footer = PanelFooter.height, preview: CGFloat = 250
    static let padding: CGFloat = 8, strip: CGFloat = 44, stripGap: CGFloat = 4
    /// 组末的「全部文件」；这一层与更深处的分界，连上下留白。
    static let total: CGFloat = 36, line: CGFloat = 13
    /// 算式的结果（画板 SearchMaybe）。
    static let answer: CGFloat = 56
    /// 选目录那样的卡（画板 SearchSetup）：标题、勾选项与说明按行算，按钮上面多空一截。
    static let cardPadding: CGFloat = 14, cardGap: CGFloat = 10, cardTitle: CGFloat = 20, cardDetail: CGFloat = 17, cardButtons: CGFloat = 28, cardButtonGap: CGFloat = 20, cardBottom: CGFloat = 11
    /// 勾选项：一行多高、行与行之间、左右两项之间，方框连同它与字之间。
    static let option: CGFloat = 18, optionLine: CGFloat = 8, optionGap: CGFloat = 22, optionBox: CGFloat = 22
    static let actionsWidth: CGFloat = 236, action: CGFloat = 28, actionsPadding: CGFloat = 6
    /// 动作浮层里的分隔线，连上下留白。
    static let actionGap: CGFloat = 11
    /// 动作层最高多少，再多就滚动。
    static let maxLayer: CGFloat = 262
    /// 改名：输入框，出错的那行小字；确认的那句话一行多高；下面的按钮；它们之间的空。
    static let nameField: CGFloat = 28, nameProblem: CGFloat = 17, askLine: CGFloat = 18, askButtons: CGFloat = 28, askGap: CGFloat = 12
    /// 内容区上限，正好 8 个单行。
    static let maxContent: CGFloat = 368
    static let maxHeight = input + maxContent + footer

    static func row(_ row: SearchModel.Row) -> CGFloat { row.isAnswer ? answer : row.item.subtitle == nil ? 44 : 50 }
    /// 浮层里几个动作连同分隔线的高度。
    static func actions(_ actions: [SearchResult.Action]) -> CGFloat { CGFloat(actions.count) * action + CGFloat(actions.dropFirst().count(where: \.startsGroup)) * actionGap }
    /// 筛选的那一行，连下面的分隔线。
    static let filter = action + actionGap
    /// 动作层现在这一页多高。
    static func layer(of model: SearchModel) -> CGFloat {
        guard let page = model.page else { return 0 }
        let body: CGFloat = switch page.content {
        case .actions, .menu: listed(model)
        case .submenu: action + listed(model)
        case .edit: ask(nameField + (page.problem.map { 6 + CGFloat(lines($0, size: 12, width: askWidth)) * nameProblem } ?? 0))
        case .ask(let ask): Self.ask(CGFloat(lines(ask.text, size: 13, width: askWidth)) * askLine)
        }
        return min(body + actionsPadding * 2, maxLayer)
    }
    private static let askWidth = actionsWidth - (actionsPadding + 10) * 2
    private static func ask(_ content: CGFloat) -> CGFloat { action + 2 + content + askGap + askButtons + 6 }
    private static func listed(_ model: SearchModel) -> CGFloat { model.isFiltering ? filter + (model.actions.isEmpty ? action : actions(model.actions)) : actions(model.actions) }
    /// 在窗口里的位置，左下角为原点。
    static func layerFrame(of model: SearchModel) -> CGRect {
        if model.openControl != nil { return CGRect(x: width - menuTrailing - actionsWidth, y: height(of: model) - menuTop - layer(of: model), width: actionsWidth, height: layer(of: model)) }
        return CGRect(x: width - 12 - actionsWidth, y: (hasFooter(model) ? footer : 0) + padding, width: actionsWidth, height: layer(of: model))
    }
    static func hasFooter(_ model: SearchModel) -> Bool { model.status != nil || !model.hints.isEmpty }
    static func height(of model: SearchModel) -> CGFloat { max(input + content(of: model) + (hasFooter(model) ? footer : 0), menuReach(of: model)) }
    /// 「筛选」从输入行右侧的按钮下面展开（画板 SearchFilter）：离窗口上边、右边多远。
    static let menuTop: CGFloat = 52, menuTrailing: CGFloat = 20
    /// 整个放得下它，也不盖住底栏，窗口至少多高。
    static func menuReach(of model: SearchModel) -> CGFloat {
        guard model.openControl != nil else { return 0 }
        // 与动作层一样，打字挑的时候照没打字时留地方。
        let title: CGFloat = if case .submenu? = model.page?.content { action } else { 0 }, whole = min(title + actions(model.allActions) + actionsPadding * 2, maxLayer)
        return menuTop + max(layer(of: model), whole) + padding + (hasFooter(model) ? footer : 0)
    }
    /// 列表的宽度，预览栏在时窄一些。
    static func list(of model: SearchModel) -> CGFloat { width - (model.selected?.item.preview == nil ? 0 : preview) }

    /// 契约里只有一个字符串：第一行是标题，换行之后是小字。
    static func split(_ text: String) -> (title: String, detail: String?) {
        let parts = text.split(separator: "\n", maxSplits: 1).map(String.init)
        return (parts.first ?? "", parts.count > 1 ? parts[1] : nil)
    }
    static func lines(_ text: String, size: CGFloat, weight: NSFont.Weight = .regular, width: CGFloat) -> Int {
        func height(_ text: String) -> CGFloat {
            NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: size, weight: weight)])
                .boundingRect(with: CGSize(width: width, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin, .usesFontLeading]).height
        }
        return max(1, Int((height(text) / height("字A")).rounded()))   // 不译：只拿来量一行多高
    }
    /// 勾选项从左到右放，放不下就换行。一个比一整行还长的独占一行，字在里面折行，不截。
    static func optionRows(_ options: [SearchControl], in inner: CGFloat) -> [(options: [SearchControl], height: CGFloat)] {
        var rows: [(options: [SearchControl], height: CGFloat)] = [], used: CGFloat = 0
        for control in options {
            let width = optionBox + ceil(NSAttributedString(string: control.title, attributes: [.font: NSFont.systemFont(ofSize: 13)]).size().width)
            if !rows.isEmpty, used + optionGap + width <= inner { rows[rows.count - 1].options.append(control); used += optionGap + width; continue }
            rows.append(([control], width <= inner ? option : CGFloat(lines(control.title, size: 13, width: inner - optionBox)) * option)); used = width
        }
        return rows
    }
    static func card(_ strip: SearchModel.Strip, in list: CGFloat) -> (title: CGFloat, options: [(options: [SearchControl], height: CGFloat)], detail: CGFloat, height: CGFloat) {
        let text = split(strip.text ?? ""), inner = list - (padding + cardPadding) * 2, options = optionRows(strip.options, in: inner)
        let title = CGFloat(lines(text.title, size: 14, weight: .medium, width: inner)) * cardTitle, detail = text.detail.map { CGFloat(lines($0, size: 12, width: inner)) * cardDetail } ?? 0
        let height = cardPadding + title + (options.isEmpty ? 0 : cardGap + options.map(\.height).reduce(0, +) + CGFloat(options.count - 1) * optionLine) + (detail > 0 ? cardGap + detail : 0)
            + (strip.button == nil && strip.moreButtons.isEmpty ? 0 : cardButtonGap + cardButtons) + cardBottom
        return (title, options, detail, height)
    }
    static func height(of block: SearchModel.Block, isFirst: Bool, in list: CGFloat) -> CGFloat {
        let content = switch block.content {
        case .row(let row): row.total == nil ? Self.row(row) : total
        case .strip(let strip): (strip.isCard ? card(strip, in: list).height : Self.strip) + gap(above: block, isFirst: isFirst)
        }
        return content + (block.heading == nil ? 0 : GroupTitle.height) + (block.isFirstDeeper ? line : 0) + (block.isLead ? stripGap : 0)
    }
    /// 提示条与上面隔开一点，排在最前面时、只是一行小字时不用。
    static func gap(above block: SearchModel.Block, isFirst: Bool) -> CGFloat {
        if case .strip(let strip) = block.content, strip.isQuiet { return 0 }
        return isFirst && block.heading == nil ? 0 : stripGap
    }
    static func empty(_ text: String) -> CGFloat { split(text).detail.map { 140 + 18 * CGFloat(lines($0, size: 12, width: width - 40)) } ?? 116 }

    static func content(of model: SearchModel) -> CGFloat {
        if model.isEmptyResult { return empty(model.emptyText) }
        let list = list(of: model), blocks = model.blocks.enumerated().map { height(of: $0.element, isFirst: $0.offset == 0, in: list) }
        guard !blocks.isEmpty else { return 0 }
        var height = blocks.reduce(padding * 2, +)
        if model.isActionsOpen, model.openControl == nil {
            // 浮层整个放得下，并从第一行下面开始，免得盖住最常选中的那一行。缩略图的下半部分可以盖住（画板 BaseSearchFileActions）。
            // 打字筛选时照没筛选时留地方，免得边打字面板边缩。
            let whole = min(actions(model.allActions) + actionsPadding * 2, maxLayer)
            height = max(height, whole == maxLayer ? maxContent : padding + blocks[0] + 13 + max(layer(of: model), whole) + padding)
        }
        if model.selected?.item.preview != nil { height = max(height, 300) }
        return min(height, maxContent)
    }
}

struct SearchView: View {
    let model: SearchModel
    let field: NSTextField
    /// 正在看交入的内容时盖在上面。
    var intake: IntakeModel?
    /// 动作层里打字的地方，由面板持有。
    var layer = NSTextField()
    /// 在选中的那一行上做一个动作，先确认、复核。
    var perform: (SearchResult.Action) -> Void = { _ in }
    /// 进出文件夹，走不动就响，与按键同一段。
    var walk: (() -> Bool) -> Void = { _ = $0() }
    /// 执行选中的；执行指定的一个动作，如提示条上的按钮。
    let execute: () -> Void, run: (SearchResult.Action) -> Void

    var body: some View {
        let isHovering = intake?.isHovering == true, isCovered = isHovering || intake?.isShowing == true
        ZStack(alignment: .top) {
            // 全透明的旁白本来就不念。不能再写 accessibilityHidden(isCovered)：传 false 会把里面各自藏好的（放大镜、收着的输入框）又露出来。
            search.opacity(isCovered ? 0 : 1).allowsHitTesting(!isCovered)
            if let intake, !isHovering { IntakeView(model: intake) }
            if isHovering { DropZone() }
        }
        .ignoresSafeArea()
    }
    private var search: some View {
        VStack(spacing: 0) {
            // 输入框始终在这一处：移出再放回会丢焦点，也会丢输入法正在组的词。交入的内容盖上来时也只是藏起来。
            InputRow {
                // 模式代替放大镜；进了文件夹或只有一个能用时仍是放大镜。
                if model.showsModes {
                    CategoryTabs(model.modes.map { ($0, $0.title) }, selection: model.mode, help: tr("Tab 换模式")) { model.choose($0) }.layoutValue(key: InputRow.Give.self, value: .modes)
                } else {
                    Image(systemName: "magnifyingglass").font(.system(size: 18)).frame(width: 22).foregroundStyle(.quiet).accessibilityHidden(true)
                }
                if let place = model.place {
                    PathTag((place.trail ?? []).map(\.title) + [place.title], symbol: place.symbol) { model.climb(to: $0) } leave: { model.leave() }.layoutValue(key: InputRow.Give.self, value: .path)
                }
                ForEach(model.conditions, id: \.id) { token in ConditionTag(token.title, symbol: token.symbol) { model.remove(token) }.layoutValue(key: InputRow.Give.self, value: .tag) }
                FieldHost(field: field).frame(maxWidth: .infinity).frame(height: 28).layoutValue(key: InputRow.Give.self, value: .field)
                if model.isLoading || model.isSlow { ProgressView().controlSize(.small).frame(width: 18, height: 18).accessibilityLabel(model.isLoading ? tr("正在查找") : tr("正在确认")).layoutValue(key: InputRow.Give.self, value: .spinner) }
                ForEach(model.controls, id: \.control.id) { source, control in
                    if control.menu == nil { ToggleTag(control.title, isOn: control.isOn) { model.toggle(control, of: source) } } else {
                        MenuTag(title: control.title, symbol: control.symbol, isOpen: model.openControl?.id == control.id) { model.toggleMenu(control.id) }
                    }
                }
                if let app = model.targetApp {
                    HStack(spacing: 13) {
                        if let icon = app.icon { Image(nsImage: icon).resizable().frame(width: 20, height: 20) }
                        Text(app.name).font(.system(size: 13)).foregroundStyle(.quiet).lineLimit(1)
                    }.fixedSize().accessibilityElement(children: .ignore).accessibilityLabel(tr("作用于\(app.name)"))
                }
            }
            .padding(.horizontal, 20).frame(height: SearchLayout.input)
            content.frame(maxWidth: .infinity, maxHeight: .infinity).overlay(alignment: .top) { Divider() }
            if SearchLayout.hasFooter(model) { footer }
        }
        // 两处展开的是同一层，只换位置：里面打字的地方不能拆了重建。
        .overlay(alignment: model.openControl == nil ? .bottomTrailing : .topTrailing) {
            let isMenu = model.openControl != nil
            ActionLayer(model: model, field: layer, execute: execute)
                .padding(.trailing, isMenu ? SearchLayout.menuTrailing : 12).padding(.top, isMenu ? SearchLayout.menuTop : 0)
                .padding(.bottom, isMenu ? 0 : SearchLayout.padding + (SearchLayout.hasFooter(model) ? SearchLayout.footer : 0))
        }
    }
    /// 底栏右侧的按键。进出以后同一处可能换成另一个按键，双击的第二下不算。
    var hints: [KeyHint] {
        model.hints.map { hint in
            switch hint {
            case .enter: KeyHint("⌘↓", tr("进入")) { if !isRepeatedClick { walk(model.enter) } }
            case .up: KeyHint("⌘↑", tr("上一级")) { if !isRepeatedClick { walk(model.leaveFolder) } }
            case .actions: KeyHint("⌘K", tr("更多动作")) { model.toggleActions() }
            }
        }
    }
    /// 状态与按键放不下时，从左边起省掉按键，状态不截。
    private var footer: some View {
        let button = model.statusButton.map { button in PanelFooter.Button(button.title, isAccent: button == .undo) { if button == .undo { model.undo() } else { model.cancelWork() } } }
        let hints = hints
        return ViewThatFits(in: .horizontal) {
            ForEach(0...(model.status == nil ? 0 : hints.count), id: \.self) { PanelFooter(status: model.status, button: button, hints: Array(hints[$0...])) }
        }
    }

    @ViewBuilder private var content: some View {
        if model.isEmptyResult {
            let text = SearchLayout.split(model.emptyText)
            VStack(spacing: 16) {
                Text(text.title).font(.system(size: 15)).foregroundStyle(.quiet)
                if let detail = text.detail { Text(detail).font(.system(size: 12)).lineSpacing(3).multilineTextAlignment(.center).foregroundStyle(.quiet).padding(.horizontal, 20) }
                HStack(spacing: 8) {
                    ForEach(Array(model.stops.enumerated()), id: \.element) { offset, stop in button(at: stop, isMain: offset == 0) }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity).contentShape(Rectangle()).onTapGesture { model.closeActions() }
        } else {
            HStack(spacing: 0) {
                resultList
                if let row = model.selected, let preview = row.item.preview {
                    PreviewPane(facts: preview.details.map { ($0.label, $0.value) }) { if let file = preview.file, !row.item.isRemote { Thumbnail(file: file, images: model.images) } }
                        .frame(width: SearchLayout.preview)
                }
            }
        }
    }

    private var resultList: some View {
        // 有应用、文件时，别的行的图标也占同样宽，名称才对得齐。
        let isWide = model.rows.contains { row in if case .file = row.item.icon { true } else { row.category.map { $0 != .commands } ?? false } }
        let blocks = model.blocks, first = blocks.first?.id, iconWidth: CGFloat = isWide ? 26 : 19
        return ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(blocks) { block in
                        VStack(spacing: 0) {
                            if let heading = block.heading { GroupTitle(heading) }
                            if block.isFirstDeeper { Divider().padding(.horizontal, 12).frame(height: SearchLayout.line) }
                            switch block.content {
                            case .row(let row): self.row(row, iconWidth: iconWidth)
                            case .strip(let strip):
                                Group { if strip.isCard { card(strip) } else { self.strip(strip) } }.padding(.top, SearchLayout.gap(above: block, isFirst: block.id == first)).padding(.bottom, block.isLead ? SearchLayout.stripGap : 0)
                            }
                        }
                    }
                }
                .padding(.horizontal, SearchLayout.padding)
                // 撑满内容区，点空白处也收起浮层。
                .frame(minHeight: max(0, SearchLayout.content(of: model) - SearchLayout.padding * 2), alignment: .top).contentShape(Rectangle())
                .onTapGesture { model.closeActions() }
            }
            .scrollBounceBehavior(.basedOnSize)
            .contentMargins(.vertical, SearchLayout.padding, for: .scrollContent)   // 滚到首行、末行时留白也在
            .onChange(of: model.selection) { reveal(proxy) }.onChange(of: model.focus) { reveal(proxy) }
            // 结果到的时候面板可能还是矮的，那时滚动会滚过头，长高后要再滚一次。
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { _ in reveal(proxy) }
        }
        .accessibilityLabel(tr("搜索结果"))
    }
    private func reveal(_ proxy: ScrollViewProxy) { if let id = model.selection.map(SearchModel.Block.ID.row) ?? model.focus?.strip.map(SearchModel.Block.ID.strip) { proxy.scrollTo(id) } }
    /// 高 28 的按钮，圆角随系统：26 起两头是半圆。
    private static let buttonRadius: CGFloat = if #available(macOS 26, *) { 14 } else { 6 }
    /// 提示条、卡片与没有结果时的按钮。键盘一直在输入框里，系统不会给它们画焦点框，停在上面时自己画。
    /// - Parameter isMain: 本来就是醒目的，没有别的可选、回车轮到它时不再加框。
    @ViewBuilder private func button(_ title: String? = nil, at stop: SearchModel.Stop, isMain: Bool = false) -> some View {
        if let name = model.button(at: stop)?.title {
            let isFocused = model.focus == stop, button = Button(title ?? name) { model.press(stop, run: run) }
            Group { if isMain { button.buttonStyle(.borderedProminent) } else { button } }.controlSize(.large)
                .accessibilityLabel(name).accessibilityAddTraits(isFocused ? .isSelected : [])
                .overlay { StopRing(isShown: isFocused && (model.isFocusChosen || !isMain), radius: Self.buttonRadius) }
        }
    }
    @ViewBuilder private func row(_ row: SearchModel.Row, iconWidth: CGFloat) -> some View {
        let isSelected = row.id == model.selection, select = { model.select(row.id) }
        // 点 › 进入后这一行就没了，双击的第二下不能落到新列表的第一条上。
        let run = { model.select(row.id); if model.selection == row.id { execute() } }
        let enter = { model.select(row.id); if model.selection == row.id { model.enter() } }
        if let total = row.total {
            TotalRow(row: row, total: total, isSelected: isSelected, leading: 24 + iconWidth, select: select, run: run)
        } else {
            SearchRow(row: row, isSelected: isSelected, number: model.number(of: row.id), iconWidth: iconWidth, hidesTexts: model.selected?.item.preview != nil, images: model.images, select: select, run: run, enter: enter,
                      menu: { menu(of: row.id) }) { perform($0, on: row.id) }
        }
    }
    private func perform(_ action: SearchResult.Action, on row: SearchModel.RowID) {
        model.select(row)
        if model.selection == row { perform(action) }
    }
    /// 一行的右键菜单，与 ⌘K 是同一份；要确认、改名、选应用的，选了以后在动作层里接着做。先选中那一行，菜单里写的键才总是对着它。
    private func menu(of id: SearchModel.RowID) -> NSMenu? {
        model.select(id)
        guard model.selection == id, let row = model.selected, !row.offered.isEmpty else { return nil }
        let menu = NSMenu()
        menu.autoenablesItems = false
        for (offset, action) in row.offered.enumerated() {
            if offset > 0, action.startsGroup { menu.addItem(.separator()) }
            menu.addItem(RowMenuItem(action, key: model.menuKey(of: action, on: row)) { perform(action, on: id) })
        }
        return menu
    }
    private func strip(_ strip: SearchModel.Strip) -> some View {
        HStack(spacing: 10) {
            if !strip.isQuiet { Image(systemName: strip.symbol).font(.system(size: 14)).frame(width: 17).foregroundStyle(.warning).accessibilityHidden(true) }
            Text(strip.text ?? tr("\(strip.source.title)：\(strip.error.map(Self.reason) ?? "")")).font(.system(size: 13)).lineLimit(2).foregroundStyle(strip.isQuiet ? AnyShapeStyle(.quiet) : AnyShapeStyle(.primary))
            Spacer(minLength: 0)
            if let stop = strip.stops.first { button(strip.error == nil ? nil : tr("重试"), at: stop) }
        }
        .padding(.leading, 14).padding(.trailing, 8).frame(height: SearchLayout.strip)
        .background(strip.isQuiet ? AnyShapeStyle(.clear) : AnyShapeStyle(.warningFill), in: .rect(cornerRadius: 9))
    }
    /// 要先做选择的提示：勾选项加几个按钮（画板 SearchSetup）。
    private func card(_ strip: SearchModel.Strip) -> some View {
        let text = SearchLayout.split(strip.text ?? ""), size = SearchLayout.card(strip, in: SearchLayout.list(of: model))
        let buttons = strip.ordered
        return VStack(alignment: .leading, spacing: 0) {
            Text(text.title).font(.system(size: 14, weight: .medium)).frame(height: size.title)
            if !strip.options.isEmpty {
                VStack(alignment: .leading, spacing: SearchLayout.optionLine) {
                    ForEach(size.options, id: \.options[0].id) { row in
                        HStack(spacing: SearchLayout.optionGap) {
                            ForEach(row.options) { option in
                                let isFocused = model.focus == .option(strip.id, option.id)
                                Toggle(option.title, isOn: Binding(get: { option.isOn }, set: { _ in model.toggle(option, of: strip.source.id) })).toggleStyle(.checkbox).font(.system(size: 13))
                                    .fixedSize(horizontal: row.height == SearchLayout.option, vertical: false)
                                    .accessibilityAddTraits(isFocused ? .isSelected : []).overlay { StopRing(isShown: isFocused, radius: 4) }
                            }
                        }.frame(height: row.height)
                    }
                }.padding(.top, SearchLayout.cardGap)
            }
            if let detail = text.detail { Text(detail).font(.system(size: 12)).foregroundStyle(.quiet).frame(height: size.detail).padding(.top, SearchLayout.cardGap) }
            Spacer(minLength: 0)
            HStack(spacing: 8) {
                if let left = buttons.left { button(at: .button(strip.id, left.id)) }
                Spacer(minLength: 0)
                ForEach(buttons.right) { action in button(at: .button(strip.id, action.id), isMain: strip.button != nil && .button(strip.id, action.id) == strip.main) }
            }
        }
        .padding(.horizontal, SearchLayout.cardPadding).padding(.top, SearchLayout.cardPadding).padding(.bottom, SearchLayout.cardBottom)
        .frame(maxWidth: .infinity, alignment: .leading).frame(height: size.height)
        .background(.page, in: .rect(cornerRadius: 9)).overlay { RoundedRectangle(cornerRadius: 9).strokeBorder(Color(nsColor: .separatorColor)) }
        .accessibilityElement(children: .contain).accessibilityLabel(text.title)
    }
    /// 面板里只需要一句话；需要授权、需要配置等有后续操作的失败在执行时由 `FailureNotice` 处理。
    private static func reason(_ error: ActionError) -> String {
        switch error {
        case .failed(_, let message), .needsSetup(let message): message
        case .needsPermission(let permission): tr("需要「\(permission.shortName)」权限")
        default: tr("暂时无法搜索")
        }
    }
}

/// 输入行。总是正好这么宽：右侧的按钮贴着右边，不会被标签挤到窗口外面。
/// 放不下时依次让：间隔，模式收成一个，打字的地方，太长的标签与路径，最后条件只剩开头或「…」，所在的文件夹仍留着。
private struct InputRow: Layout {
    enum Role { case fixed, modes, spinner, path, tag, field }
    struct Give: LayoutValueKey { static let defaultValue = Role.fixed }
    private static let gaps: ClosedRange<CGFloat> = 6...13, roomy: CGFloat = 160, least: CGFloat = 32
    /// 转圈时有时无，算模式放不放得下时总给它留着，免得边打字模式边收起、展开。
    private static let spinner: CGFloat = 18
    /// 打字的地方不到这么宽，就去挤标签；路径、条件至多挤到这么窄。画着模式时先保住 `roomy`。
    private static let steps: [(field: CGFloat, path: CGFloat, tag: CGFloat)] = [(80, 96, 96), (40, 86, 0)]

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        CGSize(width: proposal.replacingUnspecifiedDimensions().width, height: subviews.map { $0.sizeThatFits(.unspecified).height }.max() ?? 0)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var widths = subviews.map { $0[Give.self] == .field ? 0 : $0.sizeThatFits(.unspecified).width }
        let tags = subviews.indices.filter { [.path, .tag].contains(subviews[$0][Give.self]) }, count = CGFloat(subviews.count - 1)
        let modes = subviews.indices.first { subviews[$0][Give.self] == .modes }
        if let modes {
            let isSpinning = subviews.contains { $0[Give.self] == .spinner }
            let taken = widths.reduce(0, +) - widths[modes] + Self.gaps.lowerBound * count + (isSpinning ? 0 : Self.spinner + Self.gaps.lowerBound)
            widths[modes] = subviews[modes].sizeThatFits(ProposedViewSize(width: max(0, bounds.width - taken - Self.roomy), height: nil)).width
        }
        let room = bounds.width - widths.reduce(0, +), gap = min(max(((room - Self.roomy) / count).rounded(.down), Self.gaps.lowerBound), Self.gaps.upperBound)
        var left = room - gap * count
        for step in (modes == nil ? [] : [(Self.roomy, 96, 96)]) + Self.steps where left < step.field {
            // 窄的先分，用不完的留给宽的。
            var share = left + tags.map { widths[$0] }.reduce(0, +) - step.field
            for (offset, tag) in tags.sorted(by: { widths[$0] < widths[$1] }).enumerated() {
                let most = max(subviews[tag][Give.self] == .path ? step.path : step.tag, share / CGFloat(tags.count - offset))
                if most < widths[tag] { let width = subviews[tag].sizeThatFits(ProposedViewSize(width: most, height: nil)).width; left += widths[tag] - width; widths[tag] = width }
                share -= widths[tag]
            }
        }
        // 手打了很多条件，压到最短还是放不下的：后面几个先不画，条件照样有效，退格去得掉。
        var hidden: Set<Int> = []
        for tag in tags.reversed() where left < Self.least { hidden.insert(tag); left += widths[tag] + gap }
        var x = bounds.minX
        for (index, view) in subviews.enumerated() {
            if hidden.contains(index) { view.place(at: CGPoint(x: bounds.minX - 10_000, y: bounds.midY), proposal: .zero); continue }
            let width = view[Give.self] == .field ? max(0, left) : widths[index]
            view.place(at: CGPoint(x: x, y: bounds.midY), anchor: .leading, proposal: ProposedViewSize(width: width, height: bounds.height)); x += width + gap
        }
    }
}
/// 停在按钮、勾选项上的那一圈，与系统的焦点框同色。
private struct StopRing: View {
    let isShown: Bool, radius: CGFloat
    var body: some View {
        if isShown { RoundedRectangle(cornerRadius: radius + 3, style: .circular).strokeBorder(Color(nsColor: .keyboardFocusIndicatorColor), lineWidth: 3).padding(-3).allowsHitTesting(false).accessibilityHidden(true) }
    }
}
/// 正在处理的是连点的第二下。
@MainActor private var isRepeatedClick: Bool { NSApp.currentEvent.map { $0.type == .leftMouseUp && $0.clickCount > 1 } ?? false }
private struct SearchRow: View {
    let row: SearchModel.Row, isSelected: Bool, number: Int?, iconWidth: CGFloat
    /// 预览栏在时列表变窄，日期、版本这类短字收起来（画板 SearchFile）。
    let hidesTexts: Bool
    let images: SearchImages
    let select: () -> Void, run: () -> Void, enter: () -> Void, menu: @MainActor () -> NSMenu?, perform: (SearchResult.Action) -> Void

    var body: some View {
        let item = row.item, canEnter = item.enter != nil && row.unavailable == nil, isDimmed = item.isDimmed || row.unavailable != nil && !row.isDone, actions = row.offered
        let enterTitle = tr("进入「\(item.title)」⌘↓")
        ResultRow(isSelected: isSelected, isDimmed: isDimmed, height: SearchLayout.row(row), select: select, run: run) {
            if row.isAnswer { Text(item.title).font(.system(size: 20, weight: .medium)).lineLimit(1).truncationMode(.middle) } else {
                Group {
                    switch item.icon {
                    case .symbol(let symbol): Image(systemName: symbol).font(.system(size: 15))
                    case .file(let file):
                        Group { if let icon = images.icons[file] { Image(nsImage: icon).resizable().opacity(isDimmed ? 0.5 : 1) } else { Color.clear } }
                            .frame(width: 26, height: 26).onAppear { images.needIcon(file) }   // 列表是懒的，露出来的行才到这里
                    }
                }.frame(width: iconWidth)
                if let subtitle = item.subtitle {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(item.title).font(.system(size: 14)).truncationMode(.middle)
                        Text(subtitle).font(.system(size: 12)).truncationMode(item.subtitleKeepsStart ? .tail : .head).rowDetail()
                    }.lineLimit(1)
                } else {
                    Text(item.title).font(.system(size: 15)).lineLimit(1).layoutPriority(1)
                    if row.isAmbiguous { Text(item.origin).font(.system(size: 13)).rowDetail().lineLimit(1) }
                }
            }
            Spacer(minLength: 0)
            if let shortcut = item.shortcut { Text(shortcut).font(.system(size: 13)).tracking(1).rowDetail().fixedSize() }
            if row.isAnswer, isSelected, let action = item.actions.first { Text("⏎ \(action.title)").font(.system(size: 12)).rowDetail().fixedSize() }
            ForEach(item.accessories, id: \.self) { accessory in
                switch accessory {
                case .text(let text): if !hidesTexts { Text(text).font(.system(size: 12)).rowDetail().fixedSize() }
                case .symbol(let symbol, _): Image(systemName: symbol).font(.system(size: 11)).frame(width: 14).rowDetail()
                case .button(let title): Button(title, action: run).controlSize(.large).fixedSize()
                case .tag(let text): RowTag(text)
                }
            }
            if item.isRemote { Image(systemName: "cloud").font(.system(size: 12)).frame(width: 16).rowDetail() }
            if let number { KeyCap("⌘\(number)").foregroundStyle(Color.primary) }
            if canEnter {
                // 双击时，第二下可能落在新列表同一处的文件夹上，不能再进一层。
                Button { if !isRepeatedClick { enter() } } label: { Image(systemName: "chevron.right").font(.system(size: 11)).frame(width: 14).frame(maxHeight: .infinity).contentShape(Rectangle().inset(by: -8)) }
                    .buttonStyle(.plain).rowDetail().help(enterTitle)
            }
        }
        .background { RowSurface(row: row.id) }
        .overlay { RowMenuHost(menu: menu) }
        .help(row.file?.path(percentEncoded: false) ?? "")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(item.title)
        .accessibilityValue(row.spokenDetail)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction(.default, run)
        .accessibilityActions {
            // 倒着写：系统交给旁白的次序与写的相反（已实测）。第一个动作就是默认的那下，不重复。
            ForEach(actions.dropFirst(row.unavailable == nil ? 1 : 0).reversed()) { action in Button(action.title) { perform(action) } }
            if canEnter { Button(enterTitle, action: enter) }
        }
    }
}
/// 输入行右侧点了会展开一层的按钮，如「筛选」。与旁边的开关同款，展开着时垫实。
private struct MenuTag: View {
    let title: String, symbol: String?, isOpen: Bool, toggle: () -> Void

    var body: some View {
        Button(action: toggle) {
            HStack(spacing: 6) {
                if let symbol { Image(systemName: symbol).font(.system(size: 11, weight: .medium)).frame(width: 13) }
                Text(title).font(.system(size: 12, weight: .medium))
            }
            .foregroundStyle(isOpen ? AnyShapeStyle(.primary) : AnyShapeStyle(.quiet))
            .padding(.horizontal, 10).frame(height: 26).fixedSize()
            .background(isOpen ? Color.controlStrong : .clear, in: .rect(cornerRadius: 7))
            .overlay { RoundedRectangle(cornerRadius: 7).strokeBorder(Color.controlStrong) }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityLabel(title).accessibilityValue(isOpen ? tr("已展开") : tr("已收起"))
    }
}
/// 组末的「全部文件 200+」，名称与上面各行对齐。
private struct TotalRow: View {
    let row: SearchModel.Row, total: SearchCount, isSelected: Bool, leading: CGFloat
    let select: () -> Void, run: () -> Void

    var body: some View {
        ResultRow(isSelected: isSelected, height: SearchLayout.total, leading: leading, spacing: 10, select: select, run: run) {
            Text(row.item.title)
            Text(verbatim: "\(total.value)\(total.isExact ? "" : "+")").rowDetail()
        }
        .font(.system(size: 13))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(row.item.title)
        .accessibilityValue(row.spokenDetail)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction(.default, run)
    }
}
/// ⌘K 展开的动作层：动作、下一层、改名、确认都在这里，不弹窗。
private struct ActionLayer: View {
    let model: SearchModel, field: NSTextField, execute: () -> Void
    private var isNaming: Bool { if case .edit? = model.page?.content { true } else { false } }

    var body: some View {
        // 输入框始终在这一处，只是藏起来：展开的同时就要能打字，等 SwiftUI 放进来就晚了，头一个字会丢。
        ZStack(alignment: .topLeading) {
            if let page = model.page { card(page) }
            FieldHost(field: field).frame(width: model.isActionsOpen ? (isNaming ? 182 : 171) : 1, height: 17)
                .offset(x: isNaming ? 27 : 39, y: SearchLayout.actionsPadding + (isNaming || isInner ? SearchLayout.action : 0) + (isNaming ? 7.5 : 5.5))
                .opacity(isNaming || model.isFiltering ? 1 : 0).allowsHitTesting(isNaming || model.isFiltering).accessibilityHidden(!isNaming && !model.isFiltering)
        }
    }
    private var isInner: Bool { if case .submenu? = model.page?.content { true } else { false } }
    private func card(_ page: SearchModel.Page) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            switch page.content {
            case .actions, .menu: menu(isInner: false)
            case .submenu:
                HStack(spacing: 5) {
                    Button { model.closePage() } label: { Image(systemName: "chevron.left").font(.system(size: 11, weight: .medium)).frame(width: 20, height: 24).contentShape(Rectangle()) }
                        .buttonStyle(.plain).help(tr("返回")).accessibilityLabel(tr("返回"))
                    title(page)
                }.foregroundStyle(.quiet).padding(.horizontal, 4).frame(height: SearchLayout.action)
                menu(isInner: true)
            case .edit(let edit, _):
                ask(page, button: edit.button, isReady: page.problem == nil) {
                    VStack(alignment: .leading, spacing: 6) {
                        RoundedRectangle(cornerRadius: 7).fill(.page).overlay { RoundedRectangle(cornerRadius: 7).strokeBorder(page.problem == nil ? Color.accentColor : .failure, lineWidth: 2) }
                            .frame(height: SearchLayout.nameField)
                        if let problem = page.problem { Text(problem).font(.system(size: 12)).foregroundStyle(.failure).fixedSize(horizontal: false, vertical: true) }
                    }
                }
            case .ask(let question):
                ask(page, isDestructive: question.isDestructive) { Text(question.text).font(.system(size: 13)).fixedSize(horizontal: false, vertical: true) }
            }
        }
        .padding(SearchLayout.actionsPadding).frame(width: SearchLayout.actionsWidth, height: SearchLayout.layer(of: model), alignment: .top)
        .clipShape(.rect(cornerRadius: 12))
        .background {
            // 底板略微透明，底下正好压着列表里的字，先垫一层实色。
            RoundedRectangle(cornerRadius: 12).fill(.page)
            Plate()
            RoundedRectangle(cornerRadius: 12).strokeBorder(Color(nsColor: .separatorColor))
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(page.title.isEmpty ? tr("「\(model.selected?.item.title ?? "")」的动作") : page.title)
    }
    private func title(_ page: SearchModel.Page) -> some View { Text(page.title).font(.system(size: 12, weight: .medium)).foregroundStyle(.quiet).lineLimit(1) }

    @ViewBuilder private func menu(isInner: Bool) -> some View {
        let actions = model.actions, first = model.allActions.first?.id, isRow = model.openControl == nil, edges: Edge.Set = isInner || model.isFiltering ? .bottom : .vertical
        if model.isFiltering {
            Image(systemName: "magnifyingglass").font(.system(size: 12)).foregroundStyle(.quiet).frame(width: 14).padding(.leading, 10).frame(height: SearchLayout.action).accessibilityHidden(true)
            Divider().padding(.horizontal, 10).frame(height: SearchLayout.actionGap)
        }
        if actions.isEmpty {
            Text(tr("没有结果")).font(.system(size: 13)).foregroundStyle(.quiet).padding(.leading, 10).frame(height: SearchLayout.action)
        } else {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(Array(actions.enumerated()), id: \.element.id) { offset, action in
                            if offset > 0, action.startsGroup { Divider().padding(.horizontal, 10).frame(height: SearchLayout.actionGap) }
                            ActionRow(action: action, hint: action.id != first || !isRow ? nil : isInner ? (action.icon == nil ? nil : tr("默认")) : ActionRow.enter, isSelected: offset == model.actionIndex, isEnabled: !isRow || model.canAct, runsOnClick: !isRow, images: model.images) {
                                model.selectAction(action.id)
                            } run: { model.selectAction(action.id); execute() }
                        }
                    }
                }
                .scrollBounceBehavior(.basedOnSize)
                .contentMargins(edges, SearchLayout.actionsPadding, for: .scrollContent).padding(edges, -SearchLayout.actionsPadding)   // 滚起来时行从边上滑过，不在留白处截断
                .onChange(of: model.actionIndex) { if let index = model.actionIndex { proxy.scrollTo(actions[index].id) } }
            }
        }
    }
    /// 一句话或一个输入框，下面两个按钮。主按钮就是回车。
    private func ask(_ page: SearchModel.Page, button: String? = nil, isReady: Bool = true, isDestructive: Bool = false, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            title(page).frame(height: SearchLayout.action)
            content().padding(.top, 2)
            Spacer(minLength: 0)
            HStack(spacing: 8) {
                Spacer(minLength: 0)
                Button(tr("取消")) { model.closePage() }
                if isDestructive { Button(action: execute) { Text(page.title).foregroundStyle(.failure) } } else { Button(button ?? page.title, action: execute).buttonStyle(.borderedProminent).disabled(!isReady) }
            }.controlSize(.large).padding(.bottom, 6)
        }.padding(.horizontal, 10)
    }
}
private struct ActionRow: View {
    let action: SearchResult.Action
    static let enter = "⏎"
    /// 默认的那一个行尾写什么，代替它的键。
    let hint: String?
    let isSelected: Bool, isEnabled: Bool
    /// 「筛选」是给用鼠标的人的菜单，单击就选；动作层里单击只是选中，双击才执行。
    let runsOnClick: Bool
    let images: SearchImages
    let select: () -> Void, run: () -> Void
    private var isSubmenu: Bool { if case .submenu = action.effect { true } else { false } }

    var body: some View {
        ResultRow(isSelected: isSelected, isDimmed: !isEnabled, height: SearchLayout.action, leading: 10, trailing: 10, spacing: 9, radius: 6, select: runsOnClick ? { if !isRepeatedClick { run() } } : select, run: runsOnClick ? {} : run) {
            let label = HStack(spacing: 9) {
                Group {
                    switch action.icon {
                    case .file(let file):
                        Group { if let icon = images.icons[file] { Image(nsImage: icon).resizable() } else { Color.clear } }.frame(width: 16, height: 16).onAppear { images.needIcon(file) }
                    case .symbol(let symbol): Image(systemName: symbol).font(.system(size: 13))
                    case nil: if action.isOn { Image(systemName: "checkmark").font(.system(size: 12, weight: .medium)) } else if !action.symbol.isEmpty { Image(systemName: action.symbol).font(.system(size: 13)) } else { Color.clear.frame(height: 1) }   // 留着勾的位置，文字才对得齐
                    }
                }.frame(width: 16)
                Text(action.title).font(.system(size: 13)).lineLimit(1)
            }
            if action.isDestructive, !isSelected, isEnabled { label.foregroundStyle(.failure) } else { label }
            Spacer(minLength: 0)
            HStack(spacing: 4) {
                if let text = hint ?? action.key?.displayText { Text(text).tracking(hint == nil ? 1 : 0) }
                if isSubmenu { Text("›") }
            }.font(.system(size: 12)).rowDetail().fixedSize()
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(action.title)
        .accessibilityValue(action.isOn ? tr("已勾选") : hint == Self.enter ? "" : hint ?? action.key?.spokenText ?? "")
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction(.default, run)
    }
}
/// 垫在一行下面，不接鼠标：面板凭它认出按下的是哪一行，按住这里也不会把窗口拖走。
struct RowSurface: NSViewRepresentable {
    let row: SearchModel.RowID
    final class Surface: NSView {
        var row: SearchModel.RowID?
        override var mouseDownCanMoveWindow: Bool { false }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
    func makeNSView(context: Context) -> Surface { Surface() }
    func updateNSView(_ view: Surface, context: Context) { view.row = row }
}
/// 盖在行上只接右键与 ⌃ 点按，其余的点按、拖动、滚动、悬停照样落到下面的行。
/// 不用 SwiftUI 的 `.contextMenu`：它展开前不通知，没法先选中再取动作；写上键以后，菜单关着时会不会也生效，离屏证不了。
private struct RowMenuHost: NSViewRepresentable {
    let menu: @MainActor () -> NSMenu?
    func makeNSView(context: Context) -> RowMenuView { RowMenuView() }
    func updateNSView(_ view: RowMenuView, context: Context) { view.make = menu }
}
final class RowMenuView: NSView {
    var make: @MainActor () -> NSMenu? = { nil }
    /// 正在分发的事件。测试换掉。
    var event: () -> NSEvent? = { NSApp.currentEvent }
    /// 弹出来，选完或取消才返回。测试换掉。
    var pop: (NSMenu, NSEvent, NSView) -> Void = { NSMenu.popUpContextMenu($0, with: $1, for: $2) }
    override var mouseDownCanMoveWindow: Bool { false }
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let event = event(), event.type == .rightMouseDown || event.type == .leftMouseDown && event.modifierFlags.contains(.control) else { return nil }
        return super.hitTest(point)
    }
    override func rightMouseDown(with event: NSEvent) { open(event) }
    override func mouseDown(with event: NSEvent) { open(event) }
    /// 选中一行会让面板变高变矮，窗口坐标的原点跟着动：换算一次，菜单仍出在点的那一处。
    private func open(_ event: NSEvent) {
        guard let window else { return }
        let point = window.convertPoint(toScreen: event.locationInWindow)
        guard let menu = make() else { return }
        let moved = NSEvent.mouseEvent(with: event.type, location: window.convertPoint(fromScreen: point), modifierFlags: event.modifierFlags, timestamp: event.timestamp, windowNumber: event.windowNumber,
                                       context: nil, eventNumber: event.eventNumber, clickCount: event.clickCount, pressure: event.pressure)
        pop(menu, moved ?? event, self)
    }
}
/// 键只在菜单开着时有效：菜单不挂在主菜单或任何视图的 `menu` 上。
private final class RowMenuItem: NSMenuItem {
    private let run: @MainActor () -> Void
    @MainActor init(_ action: SearchResult.Action, key: KeyCombo?, run: @escaping @MainActor () -> Void) {
        self.run = run
        super.init(title: action.title, action: #selector(choose), keyEquivalent: key.flatMap(Self.characters) ?? "")
        target = self
        let flags: [(KeyCombo.Modifiers, NSEvent.ModifierFlags)] = [(.command, .command), (.option, .option), (.control, .control), (.shift, .shift)]
        keyEquivalentModifierMask = flags.reduce(into: []) { if key?.modifiers.contains($1.0) == true { $0.insert($1.1) } }
        image = NSImage(systemSymbolName: action.symbol, accessibilityDescription: nil)
        if #available(macOS 27, *) { preferredImageVisibility = .visible }   // 不写的话系统默认藏起菜单图标
        if action.isDestructive { attributedTitle = NSAttributedString(string: action.title, attributes: [.foregroundColor: NSColor.failure, .font: NSFont.menuFont(ofSize: 0)]) }
    }
    @available(*, unavailable) required init(coder: NSCoder) { fatalError() }
    /// 菜单认的字符。字母照现在的键盘布局，与 ⌘K 里写的相同。
    @MainActor private static func characters(_ key: KeyCombo) -> String? {
        switch key.keyCode {
        case 36: "\r"
        case 125: "\u{F701}"
        case 126: "\u{F700}"
        default: key.isNamedKey || key.keyText.count != 1 ? nil : key.keyText.lowercased()
        }
    }
    @MainActor @objc private func choose() { run() }
}
/// 选中文件的缩略图。取到之前先空着，明细不因此上下跳。
private struct Thumbnail: View {
    let file: URL, images: SearchImages

    var body: some View {
        ZStack {
            if let thumbnail = images.thumbnail, thumbnail.file == file {
                Image(nsImage: thumbnail.image).resizable().aspectRatio(contentMode: .fit).shadow(color: .black.opacity(0.2), radius: 5, y: 2)
            }
        }
        .frame(width: SearchImages.thumbnailSize.width, height: SearchImages.thumbnailSize.height)
        .onChange(of: file, initial: true) { images.needThumbnail(file) }
        .onDisappear { images.needThumbnail(nil) }
        .accessibilityHidden(true)
    }
}

/// 输入框由面板持有：聚焦、按键与输入法都直接走 AppKit，不经 SwiftUI 的焦点系统。
private struct FieldHost: NSViewRepresentable {
    let field: NSTextField
    func makeNSView(context: Context) -> NSTextField { field }
    func updateNSView(_ view: NSTextField, context: Context) {}
}
/// ⌘K 浮层的底板。
private struct Plate: NSViewRepresentable {
    func makeNSView(context: Context) -> FloatingPlate { FloatingPlate() }
    func updateNSView(_ view: FloatingPlate, context: Context) {}
}
