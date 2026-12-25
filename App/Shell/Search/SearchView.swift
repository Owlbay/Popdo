import AppKit
import Contracts
import Look
import SwiftUI

/// 面板各部分的尺寸。视图照它画，面板照它算高度，两边必须一致。
@MainActor enum SearchLayout {
    static let width: CGFloat = 680, input: CGFloat = 60, footer = PanelFooter.height, preview: CGFloat = 250
    static let padding: CGFloat = 8, strip: CGFloat = 44, stripGap: CGFloat = 4
    /// 组末的「全部文件」；这一层与更深处的分界，连上下留白。
    static let total: CGFloat = 36, line: CGFloat = 13
    /// 选目录那样的卡（画板 BaseSearchFirst）：标题与说明按行算，按钮上面多空一截。
    static let cardPadding: CGFloat = 14, cardGap: CGFloat = 12, cardTitle: CGFloat = 20, cardOptions: CGFloat = 18, cardDetail: CGFloat = 17, cardButtons: CGFloat = 28, cardButtonGap: CGFloat = 23
    static let actionsWidth: CGFloat = 236, action: CGFloat = 28, actionsPadding: CGFloat = 6
    /// 动作浮层里的分隔线，连上下留白。
    static let actionGap: CGFloat = 11
    /// 内容区上限，正好 8 个单行。
    static let maxContent: CGFloat = 368
    static let maxHeight = input + CategoryTabs<Int>.height + maxContent + footer

    static func row(_ item: SearchResult) -> CGFloat { item.subtitle == nil ? 44 : 50 }
    /// 浮层里几个动作连同分隔线的高度。
    static func actions(_ actions: [SearchResult.Action]) -> CGFloat { CGFloat(actions.count) * action + CGFloat(actions.dropFirst().count(where: \.startsGroup)) * actionGap }
    static func hasFooter(_ model: SearchModel) -> Bool { model.status != nil || model.hasMoreActions }
    static func height(of model: SearchModel) -> CGFloat { header(of: model) + content(of: model) + (hasFooter(model) ? footer : 0) }
    /// 输入行，连同下面的类别条。
    static func header(of model: SearchModel) -> CGFloat { input + (model.showsCategories ? CategoryTabs<Int>.height : 0) }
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
        return max(1, Int((height(text) / height("字A")).rounded()))
    }
    static func card(_ strip: SearchModel.Strip, in list: CGFloat) -> (title: CGFloat, detail: CGFloat, height: CGFloat) {
        let text = split(strip.text ?? ""), inner = list - (padding + cardPadding) * 2
        let title = CGFloat(lines(text.title, size: 14, weight: .medium, width: inner)) * cardTitle, detail = text.detail.map { CGFloat(lines($0, size: 12, width: inner)) * cardDetail } ?? 0
        let height = cardPadding + title + (strip.options.isEmpty ? 0 : cardGap + cardOptions) + (detail > 0 ? cardGap + detail : 0)
            + (strip.button == nil && strip.moreButtons.isEmpty ? 0 : cardButtonGap + cardButtons) + cardGap
        return (title, detail, height)
    }
    static func height(of block: SearchModel.Block, isFirst: Bool, in list: CGFloat) -> CGFloat {
        let content = switch block.content {
        case .row(let row): row.total == nil ? Self.row(row.item) : total
        case .strip(let strip): (strip.isCard ? card(strip, in: list).height : Self.strip) + gap(above: block, isFirst: isFirst)
        }
        return content + (block.title == nil ? 0 : GroupTitle.height) + (block.isFirstDeeper ? line : 0)
    }
    /// 提示条与上面隔开一点，排在最前面时不用。
    static func gap(above block: SearchModel.Block, isFirst: Bool) -> CGFloat { isFirst && block.title == nil ? 0 : stripGap }
    static func empty(_ text: String) -> CGFloat { split(text).detail.map { 140 + 18 * CGFloat(lines($0, size: 12, width: width - 40)) } ?? 116 }

    static func content(of model: SearchModel) -> CGFloat {
        if model.isEmptyResult { return empty(model.emptyText) }
        let list = list(of: model), blocks = model.blocks.enumerated().map { height(of: $0.element, isFirst: $0.offset == 0, in: list) }
        guard !blocks.isEmpty else { return 0 }
        var height = blocks.reduce(padding * 2, +)
        if model.isActionsOpen, let selected = model.selected {
            // 浮层整个放得下，并从第一行下面开始，免得盖住最常选中的那一行。
            let actions = Self.actions(selected.item.actions) + actionsPadding * 2
            height = max(height, padding + blocks[0] + 13 + actions + padding)
            // 也不盖住预览栏里的缩略图（画板 BaseSearchFileActions）。
            if selected.item.preview?.file != nil { height = max(height, 20 + SearchImages.thumbnailSize.height + 4 + actions + padding) }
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
    /// 执行选中的；执行指定的一个动作，如提示条上的按钮。
    let execute: () -> Void, run: (SearchResult.Action) -> Void

    var body: some View {
        let isHovering = intake?.isHovering == true, isCovered = isHovering || intake?.isShowing == true
        ZStack(alignment: .top) {
            search.opacity(isCovered ? 0 : 1).allowsHitTesting(!isCovered).accessibilityHidden(isCovered)
            if let intake, !isHovering { IntakeView(model: intake) }
            if isHovering { DropZone() }
        }
        .ignoresSafeArea()
    }
    private var search: some View {
        VStack(spacing: 0) {
            // 输入框始终在这一处：移出再放回会丢焦点，也会丢输入法正在组的词。交入的内容盖上来时也只是藏起来。
            HStack(spacing: 13) {
                Image(systemName: "magnifyingglass").font(.system(size: 18)).frame(width: 22).foregroundStyle(.quiet).accessibilityHidden(true)
                if let place = model.place {
                    PathTag((place.trail ?? []).map(\.title) + [place.title], symbol: place.symbol) { model.climb(to: $0) } leave: { model.leave() }
                }
                ForEach(model.conditions, id: \.id) { token in ConditionTag(token.title, symbol: token.symbol) { model.remove(token) } }
                FieldHost(field: field).frame(minWidth: 160).frame(height: 28)   // 标签再多也留得下打字的地方，挤的是标签
                if model.isLoading { ProgressView().controlSize(.small).frame(width: 18, height: 18).accessibilityLabel("正在查找") }
                ForEach(model.controls, id: \.control.id) { source, control in ToggleTag(control.title, isOn: control.isOn) { model.toggle(control, of: source) } }
                if let app = model.targetApp {
                    HStack(spacing: 13) {
                        if let icon = app.icon { Image(nsImage: icon).resizable().frame(width: 20, height: 20) }
                        Text(app.name).font(.system(size: 13)).foregroundStyle(.quiet).lineLimit(1)
                    }.fixedSize().accessibilityElement(children: .ignore).accessibilityLabel("作用于\(app.name)")
                }
            }
            .padding(.horizontal, 20).frame(height: SearchLayout.input)
            if model.showsCategories {
                CategoryTabs([(nil, "全部")] + model.categories.map { ($0, $0.title) }, selection: model.category) { model.choose($0) }
            }
            content.frame(maxWidth: .infinity, maxHeight: .infinity).overlay(alignment: .top) { Divider() }
            if SearchLayout.hasFooter(model) {
                PanelFooter(status: model.status, hints: model.hasMoreActions ? [KeyHint("⌘K", "更多动作")] : [])
            }
        }
    }

    @ViewBuilder private var content: some View {
        if model.isEmptyResult {
            let text = SearchLayout.split(model.emptyText)
            VStack(spacing: 16) {
                Text(text.title).font(.system(size: 15)).foregroundStyle(.quiet)
                if let detail = text.detail { Text(detail).font(.system(size: 12)).lineSpacing(3).multilineTextAlignment(.center).foregroundStyle(.quiet).padding(.horizontal, 20) }
                HStack(spacing: 8) {
                    if model.emptyActions.isEmpty, model.canClear { Button("清除输入") { model.clear() }.buttonStyle(.borderedProminent) }
                    ForEach(Array(model.emptyActions.enumerated()), id: \.element.id) { offset, action in
                        if offset == 0 { Button(action.title) { run(action) }.buttonStyle(.borderedProminent) } else { Button(action.title) { run(action) } }
                    }
                }.controlSize(.large)
            }
        } else {
            HStack(spacing: 0) {
                resultList
                if let row = model.selected, let preview = row.item.preview {
                    PreviewPane(facts: preview.details.map { ($0.label, $0.value) }) { if let file = preview.file { Thumbnail(file: file, images: model.images) } }
                        .frame(width: SearchLayout.preview)
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if model.isActionsOpen, let row = model.selected { actionList(row).padding(.trailing, 12).padding(.bottom, SearchLayout.padding) }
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
                            if let title = block.title { GroupTitle(title.title) }
                            if block.isFirstDeeper { Divider().padding(.horizontal, 12).frame(height: SearchLayout.line) }
                            switch block.content {
                            case .row(let row): self.row(row, iconWidth: iconWidth)
                            case .strip(let strip):
                                Group { if strip.isCard { card(strip) } else { self.strip(strip) } }.padding(.top, SearchLayout.gap(above: block, isFirst: block.id == first))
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
            .onChange(of: model.selection) { reveal(proxy) }
            // 结果到的时候面板可能还是矮的，那时滚动会滚过头，长高后要再滚一次。
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { _ in reveal(proxy) }
        }
        .accessibilityLabel("搜索结果")
    }
    private func reveal(_ proxy: ScrollViewProxy) { if let id = model.selection { proxy.scrollTo(SearchModel.Block.ID.row(id)) } }
    @ViewBuilder private func row(_ row: SearchModel.Row, iconWidth: CGFloat) -> some View {
        let isSelected = row.id == model.selection, select = { model.select(row.id) }
        // 点 › 进入后这一行就没了，双击的第二下不能落到新列表的第一条上。
        let run = { model.select(row.id); if model.selection == row.id { execute() } }
        let enter = { model.select(row.id); if model.selection == row.id { model.enter() } }
        if let total = row.total {
            TotalRow(row: row, total: total, isSelected: isSelected, leading: 24 + iconWidth, select: select, run: run)
        } else {
            SearchRow(row: row, isSelected: isSelected, number: model.number(of: row.id), iconWidth: iconWidth, hidesTexts: model.selected?.item.preview != nil, images: model.images, select: select, run: run, enter: enter)
        }
    }
    private func strip(_ strip: SearchModel.Strip) -> some View {
        HStack(spacing: 10) {
            Image(systemName: strip.symbol).font(.system(size: 14)).frame(width: 17).foregroundStyle(.warning).accessibilityHidden(true)
            Text(strip.text ?? "\(strip.source.title)：\(strip.error.map(Self.reason) ?? "")").font(.system(size: 13)).lineLimit(2)
            Spacer(minLength: 0)
            switch strip.button {
            case .retry: Button("重试") { model.retry(strip.source.id) }.controlSize(.large).accessibilityLabel("重试\(strip.source.title)")
            case .action(let action): Button(action.title) { run(action) }.controlSize(.large)
            case nil: EmptyView()
            }
        }
        .padding(.leading, 14).padding(.trailing, 8).frame(height: SearchLayout.strip)
        .background(.warningFill, in: .rect(cornerRadius: 9))
    }
    /// 要先做选择的提示：勾选项加几个按钮（画板 BaseSearchFirst）。
    private func card(_ strip: SearchModel.Strip) -> some View {
        let text = SearchLayout.split(strip.text ?? ""), size = SearchLayout.card(strip, in: SearchLayout.list(of: model))
        // 主按钮在最右，其余依次往左；多于一个时最后那个单独靠左。
        let last = strip.moreButtons.count > 1 ? strip.moreButtons.last : nil, rest = strip.moreButtons.prefix(last == nil ? 1 : strip.moreButtons.count - 1).reversed()
        return VStack(alignment: .leading, spacing: 0) {
            Text(text.title).font(.system(size: 14, weight: .medium)).frame(height: size.title)
            if !strip.options.isEmpty {
                HStack(spacing: 22) {
                    ForEach(strip.options) { option in
                        Toggle(option.title, isOn: Binding(get: { option.isOn }, set: { _ in model.toggle(option, of: strip.source.id) })).toggleStyle(.checkbox).font(.system(size: 13)).lineLimit(1)
                    }
                }.frame(height: SearchLayout.cardOptions).padding(.top, SearchLayout.cardGap)
            }
            if let detail = text.detail { Text(detail).font(.system(size: 12)).foregroundStyle(.quiet).frame(height: size.detail).padding(.top, SearchLayout.cardGap) }
            Spacer(minLength: 0)
            HStack(spacing: 8) {
                if let last { Button(last.title) { run(last) } }
                Spacer(minLength: 0)
                ForEach(rest) { action in Button(action.title) { run(action) } }
                if case .action(let action) = strip.button { Button(action.title) { run(action) }.buttonStyle(.borderedProminent) }
            }.controlSize(.large)
        }
        .padding(.horizontal, SearchLayout.cardPadding).padding(.top, SearchLayout.cardPadding).padding(.bottom, SearchLayout.cardGap)
        .frame(maxWidth: .infinity, alignment: .leading).frame(height: size.height)
        .background(.page, in: .rect(cornerRadius: 9)).overlay { RoundedRectangle(cornerRadius: 9).strokeBorder(Color(nsColor: .separatorColor)) }
        .accessibilityElement(children: .contain).accessibilityLabel(text.title)
    }
    private func actionList(_ row: SearchModel.Row) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(row.item.actions.enumerated()), id: \.element.id) { offset, action in
                if offset > 0, action.startsGroup { Divider().padding(.horizontal, 10).frame(height: SearchLayout.actionGap) }
                ActionRow(action: action, isDefault: offset == 0, isSelected: offset == model.actionIndex, isEnabled: row.unavailable == nil) {
                    model.selectAction(action.id)
                } run: { model.selectAction(action.id); execute() }
            }
        }
        .padding(SearchLayout.actionsPadding).frame(width: SearchLayout.actionsWidth)
        .background {
            // 底板略微透明，底下正好压着列表里的字，先垫一层实色。
            RoundedRectangle(cornerRadius: 12).fill(.page)
            Plate()
            RoundedRectangle(cornerRadius: 12).strokeBorder(Color(nsColor: .separatorColor))
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("「\(row.item.title)」的动作")
    }
    /// 面板里只需要一句话；需要授权、需要配置等有后续操作的失败在执行时由 `FailureNotice` 处理。
    private static func reason(_ error: ActionError) -> String {
        switch error {
        case .failed(_, let message), .needsSetup(let message): message
        case .needsPermission(let permission): "需要「\(permission.title)」权限"
        default: "暂时无法搜索"
        }
    }
}

private struct SearchRow: View {
    let row: SearchModel.Row, isSelected: Bool, number: Int?, iconWidth: CGFloat
    /// 预览栏在时列表变窄，日期、版本这类短字收起来（画板 SearchFile）。
    let hidesTexts: Bool
    let images: SearchImages
    let select: () -> Void, run: () -> Void, enter: () -> Void
    /// 正在处理的是连点的第二下。
    private var isRepeatedClick: Bool { NSApp.currentEvent.map { $0.type == .leftMouseUp && $0.clickCount > 1 } ?? false }

    var body: some View {
        let item = row.item, canEnter = item.enter != nil && row.unavailable == nil, isDimmed = item.isDimmed || row.unavailable != nil
        ResultRow(isSelected: isSelected, isDimmed: isDimmed, height: SearchLayout.row(item), select: select, run: run) {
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
                    Text(subtitle).font(.system(size: 12)).truncationMode(.head).rowDetail()
                }.lineLimit(1)
            } else {
                Text(item.title).font(.system(size: 15)).lineLimit(1).layoutPriority(1)
                if row.isAmbiguous { Text(item.origin).font(.system(size: 13)).rowDetail().lineLimit(1) }
            }
            Spacer(minLength: 0)
            if let shortcut = item.shortcut { Text(shortcut).font(.system(size: 13)).tracking(1).rowDetail().fixedSize() }
            ForEach(item.accessories, id: \.self) { accessory in
                switch accessory {
                case .text(let text): if !hidesTexts { Text(text).font(.system(size: 12)).rowDetail().fixedSize() }
                case .symbol(let symbol, _): Image(systemName: symbol).font(.system(size: 11)).frame(width: 14).rowDetail()
                case .button(let title): Button(title, action: run).controlSize(.large).fixedSize()
                case .tag(let text): RowTag(text)
                }
            }
            if let number { KeyCap("⌘\(number)").foregroundStyle(Color.primary) }
            if canEnter {
                // 双击时，第二下可能落在新列表同一处的文件夹上，不能再进一层。
                Button { if !isRepeatedClick { enter() } } label: { Image(systemName: "chevron.right").font(.system(size: 11)).frame(width: 14).frame(maxHeight: .infinity).contentShape(Rectangle().inset(by: -8)) }
                    .buttonStyle(.plain).rowDetail().help("进入「\(item.title)」")
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(item.title)
        .accessibilityValue(row.spokenDetail)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction(.default, run)
        .accessibilityActions { if canEnter { Button("进入「\(item.title)」", action: enter) } }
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
private struct ActionRow: View {
    let action: SearchResult.Action, isDefault: Bool, isSelected: Bool, isEnabled: Bool
    let select: () -> Void, run: () -> Void

    var body: some View {
        ResultRow(isSelected: isSelected, isDimmed: !isEnabled, height: SearchLayout.action, leading: 10, trailing: 10, spacing: 9, radius: 6, select: select, run: run) {
            Image(systemName: action.symbol).font(.system(size: 13)).frame(width: 16)
            Text(action.title).font(.system(size: 13)).lineLimit(1)
            Spacer(minLength: 0)
            if isDefault { Text("⏎").font(.system(size: 12)).rowDetail() } else if let key = action.key { Text(key.displayText).font(.system(size: 12)).tracking(1).rowDetail() }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(action.title)
        .accessibilityValue(isDefault ? "" : action.key?.spokenText ?? "")
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction(.default, run)
    }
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
