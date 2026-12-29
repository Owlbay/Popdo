import AppKit
import Contracts
import Look
import SwiftUI
import Words

/// 面板各部分的尺寸，照画板 ClipHistory。
@MainActor enum HistoryLayout {
    static let width: CGFloat = 720, head: CGFloat = 60, filter: CGFloat = 42, warning: CGFloat = 48, list: CGFloat = 304, failure: CGFloat = 46, footer = PanelFooter.height
    static let row: CGFloat = 40, preview: CGFloat = 264, actions: CGFloat = 240, action: CGFloat = 30, radius: CGFloat = 16
    /// 行与行之间、列表头尾留的空。
    static let gap: CGFloat = 1, inset: CGFloat = 8, pitch = row + gap
    /// 警告条与失败条都在时。
    static let tallest = head + filter + warning + list + failure + footer
}

struct HistoryPanelView: View {
    let model: HistoryPanelModel
    let field: NSTextField
    @State private var position = ScrollPosition()

    var body: some View {
        VStack(spacing: 0) {
            head
            filters
            if let warning = model.warning { strip(warning) }
            content.frame(height: HistoryLayout.list)
            if let failure = model.failure { failed(failure) }
            footer
        }
        .frame(width: HistoryLayout.width)
        .overlay(alignment: .bottomTrailing) { if model.actionIndex != nil { actionList.padding(.trailing, 12).padding(.bottom, 46) } }
        // 「清除筛选」「管理收藏」会从别处改掉搜索词。
        .onChange(of: model.query) { if field.stringValue != model.query { field.stringValue = model.query } }
    }

    // MARK: 顶部

    private var head: some View {
        HStack(spacing: 12) {
            ConditionTag(tr("剪贴板历史"), symbol: "clipboard").accessibilityAddTraits(.isHeader)
            HistoryFieldHost(field: field).frame(height: 26)
            if !model.query.isEmpty {
                Button { model.type("") } label: { Image(systemName: "xmark").font(.system(size: 12)).frame(width: 30, height: 28).contentShape(Rectangle()) }
                    .buttonStyle(.plain).help(tr("清除搜索")).accessibilityLabel(tr("清除搜索"))
            }
        }
        .padding(.leading, 16).padding(.trailing, 14).frame(height: HistoryLayout.head)
    }
    private var filters: some View {
        HStack(spacing: 8) {
            HStack(spacing: 2) {
                ForEach(HistoryPanelModel.Filter.allCases, id: \.self) { filter in
                    let isOn = model.filter == filter
                    Button { model.choose(filter) } label: {
                        Text(filter.title).font(.system(size: 12, weight: isOn ? .medium : .regular)).padding(.horizontal, 13).frame(height: 24)
                            .background { if isOn { RoundedRectangle(cornerRadius: 6).fill(.segment).shadow(color: .black.opacity(0.18), radius: 1.5, y: 1) } }
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).accessibilityAddTraits(isOn ? .isSelected : [])
                }
            }
            .padding(2).background(.control, in: .rect(cornerRadius: 8))
            .accessibilityElement(children: .contain).accessibilityLabel(tr("类型"))
            Spacer(minLength: 0)
            Button { model.toggleFavorites() } label: {
                Image(systemName: model.onlyFavorites ? "star.fill" : "star").font(.system(size: 14)).frame(width: 34, height: 28)
                    .foregroundStyle(model.onlyFavorites ? AnyShapeStyle(Color(nsColor: .alternateSelectedControlTextColor)) : AnyShapeStyle(.primary))
                    .background(model.onlyFavorites ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.clear), in: .rect(cornerRadius: 8))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain).help(tr("只看收藏")).accessibilityLabel(tr("只看收藏")).accessibilityAddTraits(model.onlyFavorites ? .isSelected : [])
        }
        .padding(.leading, 16).padding(.trailing, 12).padding(.bottom, 10).frame(height: HistoryLayout.filter, alignment: .bottom)
        .overlay(alignment: .bottom) { Divider() }
    }
    private func strip(_ warning: HistoryPanelModel.Warning) -> some View {
        HStack(spacing: 10) {
            Image(systemName: warning == .paused ? "pause" : "exclamationmark.triangle").font(.system(size: 14)).frame(width: 18).foregroundStyle(.warning).accessibilityHidden(true)
            Text(title(of: warning)).font(.system(size: 13, weight: .medium))
            Spacer(minLength: 0)
            switch warning {
            case .paused: Button(tr("继续")) { model.resume() }.buttonStyle(.borderedProminent).controlSize(.large)
            case .noAccess: Button(tr("去允许")) { model.allowAccess() }.controlSize(.large)
            case .diskLow: EmptyView()
            case .diskFull: Button { model.goToClear() } label: { Text(tr("清除历史…")).foregroundStyle(.failure) }.controlSize(.large)
            }
        }
        .padding(.leading, 18).padding(.trailing, 10).frame(height: HistoryLayout.warning).background(.warningFill)
    }

    private func title(of warning: HistoryPanelModel.Warning) -> String {
        switch warning {
        case .paused: tr("已暂停记录")
        case .noAccess: tr("没有读取剪贴板的权限")
        case .diskLow: tr("没有在记录：磁盘剩余不到 1 GB")
        case .diskFull: tr("没有在记录：磁盘已满")
        }
    }

    // MARK: 列表

    @ViewBuilder private var content: some View {
        if let empty = model.empty {
            HStack(spacing: 12) {
                switch empty {
                case .noRecords: Text(tr("还没有记录"))
                case .noMatches: Text(tr("没有匹配的记录")); Button(tr("清除筛选")) { model.clearFilters() }.foregroundStyle(Color.primary).controlSize(.large)   // 不写就跟着说明发灰，像停用了
                case .unreadable: Text(tr("历史读不出来")); Button { model.goToClear() } label: { Text(tr("清除历史…")).foregroundStyle(.failure) }.controlSize(.large)
                }
            }
            .font(.system(size: 14)).foregroundStyle(.quiet).frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if model.isWaiting {
            ProgressView().controlSize(.small).accessibilityLabel(tr("正在查找")).frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            HStack(spacing: 0) {
                list
                HistoryPreview(model: model).frame(width: HistoryLayout.preview)
            }
        }
    }
    private var list: some View {
        ScrollView {
            LazyVStack(spacing: HistoryLayout.gap) {
                ForEach(model.rows) { row in
                    HistoryRowView(row: row, isSelected: row.id == model.selection, isBroken: model.broken.contains(row.id), thumbnail: model.thumbnails[row.id], words: model.words, now: model.now) { model.select(row.id) } run: { model.run(row: row.id) }
                        .overlay { RowMenuHost { rowMenu(model, row: row.id) } }
                        .onAppear { if row.kind == .image { model.needThumbnail(of: row.id) } }
                }
            }
            .padding(.horizontal, 8)
            .frame(height: max(0, CGFloat(model.rows.count) * HistoryLayout.pitch - HistoryLayout.gap), alignment: .top)   // 高度是定数，滚到哪里模型算得准
        }
        .scrollPosition($position)
        .scrollBounceBehavior(.basedOnSize)
        .contentMargins(.vertical, HistoryLayout.inset, for: .scrollContent)
        .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y + $0.contentInsets.top } action: { _, y in model.scrolled(to: y) }
        .onChange(of: model.scroll, initial: true) { position.scrollTo(y: model.scroll.y) }
        .accessibilityLabel(tr(key: .init("history.list", defaultValue: "记录", comment: "历史列表的旁白名")))
    }

    // MARK: 底部

    private func failed(_ failure: HistoryPanelModel.Failure) -> some View {
        HStack(spacing: 9) {
            Image(systemName: "exclamationmark.triangle").font(.system(size: 14)).frame(width: 17).foregroundStyle(.failure).accessibilityHidden(true)
            Text(failure.text).font(.system(size: 13))
            Spacer(minLength: 0)
            if failure.offersDelete { Button { model.deleteFailed() } label: { Text(tr("删除这条")).foregroundStyle(.failure) }.controlSize(.large) }
        }
        .padding(.leading, 14).padding(.trailing, 8).frame(height: HistoryLayout.failure).overlay(alignment: .top) { Divider() }
    }
    private var footer: some View { PanelFooter(hints: model.selected == nil ? [] : [KeyHint("⏎", tr("复制")), KeyHint("⌘K", tr("更多动作")) { model.toggleActions() }]) }
    private var actionList: some View {
        let actions = model.actions
        return VStack(spacing: 0) {
            ForEach(Array(actions.enumerated()), id: \.element.id) { offset, action in
                if offset > 0, action.isApart, !actions[offset - 1].isApart { Divider().padding(.horizontal, 10).padding(.vertical, 5) }
                HistoryActionRow(action: action, isSelected: offset == model.actionIndex) { model.run(action) }.onHover { if $0 { model.point(at: action.id) } }
            }
        }
        .padding(6).frame(width: HistoryLayout.actions)
        .background {
            // 底下压着列表里的字，要一层实色。
            RoundedRectangle(cornerRadius: 12).fill(.topBar).shadow(color: .black.opacity(0.28), radius: 20, y: 10)
            RoundedRectangle(cornerRadius: 12).strokeBorder(Color(nsColor: .separatorColor))
        }
        .accessibilityElement(children: .contain).accessibilityLabel(tr("更多动作"))
    }
}

private struct HistoryRowView: View {
    let row: HistoryRow, isSelected: Bool, isBroken: Bool, thumbnail: CGImage?, words: [String], now: Date
    let select: () -> Void, run: () -> Void

    var body: some View {
        ResultRow(isSelected: isSelected, height: HistoryLayout.row, leading: 6, spacing: 9, select: select, run: run) {
            lead.frame(width: 44)
            Text(Highlight.apply(words, to: row.title)).font(.system(size: 14)).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
            Group {
                if isBroken { Image(systemName: "exclamationmark.triangle").font(.system(size: 12)).accessibilityLabel(tr("有文件找不到")) }
                if row.isFavorite { Image(systemName: "star.fill").font(.system(size: 10.5)).accessibilityLabel(tr(key: .init("clip.starred", defaultValue: "收藏", comment: "这一条已收藏"))) }
                Text(RowText.time(row.copiedAt, now: now)).font(.system(size: 12)).monospacedDigit().fixedSize()
            }.rowDetail()
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction(.default, run)
    }
    @ViewBuilder private var lead: some View {
        switch row.kind {
        case .text: Image(systemName: "text.alignleft").font(.system(size: 14)).accessibilityLabel(HistoryKind.text.title)
        case .url: Image(systemName: "link").font(.system(size: 14)).accessibilityLabel(tr(key: .init("link.one", defaultValue: "网址", comment: "单条网址")))
        case .files: Image(systemName: row.isGroup ? "doc.on.doc" : "doc").font(.system(size: 14)).accessibilityLabel(tr(key: .init("file.one", defaultValue: "文件", comment: "单个文件")))
        case .image:
            Group {
                if let thumbnail { Image(decorative: thumbnail, scale: 2).resizable().aspectRatio(contentMode: .fill) } else { Color(nsColor: .quaternarySystemFill) }
            }
            .frame(width: 44, height: 28).clipShape(.rect(cornerRadius: 4))
            .overlay { RoundedRectangle(cornerRadius: 4).strokeBorder(.black.opacity(0.16)) }
            .accessibilityLabel(tr(key: .init("image.one", defaultValue: "图片", comment: "单张图片")))
        }
    }
}

private struct HistoryActionRow: View {
    let action: HistoryPanelModel.Action, isSelected: Bool, run: () -> Void
    var body: some View {
        // 像菜单那样点一下就做，不分单击双击。
        ResultRow(isSelected: isSelected, height: HistoryLayout.action, leading: 10, trailing: 10, spacing: 9, radius: 6, select: run, run: {}) {
            HStack(spacing: 9) {
                Image(systemName: action.symbol).font(.system(size: 13)).frame(width: 16)
                Text(action.title).font(.system(size: 13)).lineLimit(1)
            }.foregroundStyle(isSelected ? AnyShapeStyle(Color(nsColor: .alternateSelectedControlTextColor)) : action.isDestructive ? AnyShapeStyle(.failure) : AnyShapeStyle(.primary))
            Spacer(minLength: 0)
            if let key = action.key { Text(key.displayText).font(.system(size: 12)).tracking(1).rowDetail() }
        }
        .accessibilityElement(children: .combine).accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction(.default, run)
    }
}

/// 盖在行上只接右键与 ⌃ 点按，其余的点按、滚动、悬停照样落到下面的行。
/// 不用 SwiftUI 的 `.contextMenu` 加 `.keyboardShortcut`：菜单没开着时那些键会不会生效，离屏证不了，而删除撤不回。
private struct RowMenuHost: NSViewRepresentable {
    let menu: @MainActor () -> NSMenu?
    func makeNSView(context: Context) -> RowMenuView { RowMenuView() }
    func updateNSView(_ view: RowMenuView, context: Context) { view.make = menu }
}
final class RowMenuView: NSView {
    var make: @MainActor () -> NSMenu? = { nil }
    /// 正在分发的事件。测试换掉。
    var event: () -> NSEvent? = { NSApp.currentEvent }
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let event = event(), event.type == .rightMouseDown || event.type == .leftMouseDown && event.modifierFlags.contains(.control) else { return nil }
        return super.hitTest(point)
    }
    override func menu(for event: NSEvent) -> NSMenu? { make() }
}

/// 一行的右键菜单，从 `actions` 生成。键只在菜单开着时有效：它不挂在主菜单或任何视图的 `menu` 上。
@MainActor private func rowMenu(_ model: HistoryPanelModel, row: Int64) -> NSMenu? {
    guard let actions = model.menuActions(for: row) else { return nil }
    let menu = NSMenu()
    menu.autoenablesItems = false
    for (offset, action) in actions.enumerated() {
        if offset > 0, action.isApart, !actions[offset - 1].isApart { menu.addItem(.separator()) }
        menu.addItem(RowMenuItem(action) { [weak model] in model?.run(action, on: row) })
    }
    return menu
}
private final class RowMenuItem: NSMenuItem {
    /// 固定按键里用到的几个键码。
    private static let characters: [UInt16: String] = [HistoryComponent.Keys.copy.keyCode: "\r", HistoryComponent.Keys.edit.keyCode: "e",
                                                       HistoryComponent.Keys.favorite.keyCode: "d", HistoryComponent.Keys.delete.keyCode: "\u{8}"]
    private let run: @MainActor () -> Void
    init(_ action: HistoryPanelModel.Action, run: @escaping @MainActor () -> Void) {
        self.run = run
        super.init(title: action.title, action: #selector(choose), keyEquivalent: action.key.flatMap { Self.characters[$0.keyCode] } ?? "")
        target = self
        var modifiers: NSEvent.ModifierFlags = []
        for (modifier, flag) in [(KeyCombo.Modifiers.command, NSEvent.ModifierFlags.command), (.option, .option), (.control, .control), (.shift, .shift)] where action.key?.modifiers.contains(modifier) == true { modifiers.insert(flag) }
        keyEquivalentModifierMask = modifiers
        image = NSImage(systemSymbolName: action.symbol, accessibilityDescription: nil)
        if #available(macOS 27, *) { preferredImageVisibility = .visible }   // 不写的话系统默认藏起菜单图标
        if action.isDestructive { attributedTitle = NSAttributedString(string: action.title, attributes: [.foregroundColor: NSColor.failure, .font: NSFont.menuFont(ofSize: 0)]) }
    }
    @available(*, unavailable) required init(coder: NSCoder) { fatalError() }
    @MainActor @objc private func choose() { run() }
}

/// 右侧预览栏。
private struct HistoryPreview: View {
    let model: HistoryPanelModel
    var body: some View {
        PreviewPane(facts: model.detail.map(facts) ?? [], isFilling: true, padding: 18, spacing: 16) {
            if let detail = model.detail {
                switch detail.kind {
                case .text, .url:
                    ScrollView {
                        Text(Highlight.apply(model.words, to: detail.text)).font(.system(size: 13)).lineSpacing(5.5).textSelection(.disabled).frame(maxWidth: .infinity, alignment: .leading)
                    }.scrollBounceBehavior(.basedOnSize)
                case .image:
                    if let image = model.image {
                        Image(decorative: image, scale: 2).resizable().aspectRatio(contentMode: .fit).clipShape(.rect(cornerRadius: 6))
                            .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(.black.opacity(0.16)) }
                            .frame(maxWidth: 227, maxHeight: 200).frame(maxHeight: .infinity)
                    }
                case .files:
                    ScrollView {
                        VStack(alignment: .leading, spacing: 15) { ForEach(Array(detail.files.enumerated()), id: \.offset) { file($0.element) } }.frame(maxWidth: .infinity, alignment: .leading)
                    }.scrollBounceBehavior(.basedOnSize)
                }
            }
        }
    }
    private func facts(_ detail: HistoryDetail) -> [(label: String, value: String)] {
        [(tr("复制于"), RowText.moment(detail.copiedAt, now: model.now))] + (detail.kind == .text ? [(tr("字数"), "\(detail.characters)")] : [])
            + (detail.kind == .image ? [(tr("尺寸"), "\(detail.width) × \(detail.height)"), (tr("大小"), RowText.size(detail.bytes))] : [])
    }
    private func file(_ url: URL) -> some View {
        let isMissing = model.missing.contains(url)
        return HStack(spacing: 9) {
            Image(systemName: isMissing ? "exclamationmark.triangle" : "doc").font(.system(size: 14)).frame(width: 18).foregroundStyle(isMissing ? AnyShapeStyle(.warning) : AnyShapeStyle(.primary)).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(url.lastPathComponent).font(.system(size: 13)).lineLimit(1).truncationMode(.middle)
                Text(isMissing ? tr("找不到原文件") : RowText.place(of: url)).font(.system(size: 12)).lineLimit(1).foregroundStyle(isMissing ? AnyShapeStyle(.warning) : AnyShapeStyle(.quiet))
            }
        }.help(url.path).accessibilityElement(children: .combine)
    }
}

/// 命中的字加粗加下划线。
private enum Highlight {
    static func apply(_ words: [String], to text: String) -> AttributedString {
        var result = AttributedString(text)
        for range in RowText.matches(words, in: text) {
            guard let start = AttributedString.Index(range.lowerBound, within: result), let end = AttributedString.Index(range.upperBound, within: result) else { continue }
            result[start..<end].inlinePresentationIntent = .stronglyEmphasized
            result[start..<end].underlineStyle = .single
        }
        return result
    }
}
/// 输入框由面板持有：聚焦、按键与输入法都直接走 AppKit。
private struct HistoryFieldHost: NSViewRepresentable {
    let field: NSTextField
    func makeNSView(context: Context) -> NSTextField { field }
    func updateNSView(_ view: NSTextField, context: Context) {}
}
