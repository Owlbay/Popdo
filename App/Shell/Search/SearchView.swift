import AppKit
import Contracts
import Look
import SwiftUI

/// 面板各部分的尺寸。视图照它画，面板照它算高度，两边必须一致。
@MainActor enum SearchLayout {
    static let width: CGFloat = 680, input: CGFloat = 60, footer = PanelFooter.height, preview: CGFloat = 250
    static let padding: CGFloat = 8, strip: CGFloat = 44, stripGap: CGFloat = 4, empty: CGFloat = 150
    static let actionsWidth: CGFloat = 236, action: CGFloat = 28, actionsPadding: CGFloat = 6
    /// 动作浮层里的分隔线，连上下留白。
    static let actionGap: CGFloat = 11
    /// 内容区上限，正好 8 个单行。
    static let maxContent: CGFloat = 368
    static let maxHeight = input + maxContent + footer

    static func row(_ item: SearchResult) -> CGFloat { item.subtitle == nil ? 44 : 50 }
    /// 浮层里几个动作连同分隔线的高度。
    static func actions(_ actions: [SearchResult.Action]) -> CGFloat { CGFloat(actions.count) * action + CGFloat(actions.dropFirst().count(where: \.startsGroup)) * actionGap }
    static func hasFooter(_ model: SearchModel) -> Bool { model.status != nil || model.hasMoreActions }
    static func height(of model: SearchModel) -> CGFloat { input + content(of: model) + (hasFooter(model) ? footer : 0) }

    static func content(of model: SearchModel) -> CGFloat {
        if model.isEmptyResult { return empty }
        var blocks = model.rows.map { row($0.item) }
        let strips = model.strips.count
        if strips > 0 { blocks.append(CGFloat(strips) * (strip + stripGap) - (model.rows.isEmpty ? stripGap : 0)) }
        guard !blocks.isEmpty else { return 0 }
        var height = blocks.reduce(padding * 2, +)
        if model.isActionsOpen, let selected = model.selected, let first = model.rows.first {
            // 浮层整个放得下，并从第一行下面开始，免得盖住最常选中的那一行。
            let actions = Self.actions(selected.item.actions) + actionsPadding * 2
            height = max(height, padding + row(first.item) + 13 + actions + padding)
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
                ForEach(model.tokens, id: \.id) { token in ConditionTag(token.title, symbol: token.symbol) { model.remove(token) } }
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
            content.frame(maxWidth: .infinity, maxHeight: .infinity).overlay(alignment: .top) { Divider() }
            if SearchLayout.hasFooter(model) {
                PanelFooter(status: model.status, hints: model.hasMoreActions ? [KeyHint("⌘K", "更多动作")] : [])
            }
        }
    }

    @ViewBuilder private var content: some View {
        if model.isEmptyResult {
            VStack(spacing: 16) {
                Text("没有结果").font(.system(size: 15)).foregroundStyle(.quiet)
                HStack(spacing: 8) {
                    if model.emptyActions.isEmpty { Button("清除输入") { model.clear() }.buttonStyle(.borderedProminent) }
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
        // 有文件图标时，别的行的图标也占同样宽，名称才对得齐。
        let hasFiles = model.rows.contains { if case .file = $0.item.icon { true } else { false } }
        return ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(model.rows) { row in
                        SearchRow(row: row, isSelected: row.id == model.selection, iconWidth: hasFiles ? 26 : 19, hidesTexts: model.selected?.item.preview != nil, images: model.images) {
                            model.select(row.id)
                        } run: { model.select(row.id); execute() }
                    }
                    if !model.strips.isEmpty { stripList.padding(.top, model.rows.isEmpty ? 0 : SearchLayout.stripGap) }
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
    private func reveal(_ proxy: ScrollViewProxy) { if let id = model.selection { proxy.scrollTo(id) } }
    private var stripList: some View {
        VStack(spacing: SearchLayout.stripGap) {
            ForEach(model.strips) { strip in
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
        }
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
    let row: SearchModel.Row, isSelected: Bool, iconWidth: CGFloat
    /// 预览栏在时列表变窄，日期、版本这类短字收起来（画板 SearchFile）。
    let hidesTexts: Bool
    let images: SearchImages
    let select: () -> Void, run: () -> Void

    var body: some View {
        let item = row.item, isDimmed = item.isDimmed || row.unavailable != nil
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
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(item.title)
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
