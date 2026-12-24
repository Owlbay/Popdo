import AppKit
import Contracts
import Look
import SwiftUI

/// 面板各部分的尺寸，照画板 ClipHistory。
enum HistoryLayout {
    static let width: CGFloat = 720, head: CGFloat = 60, filter: CGFloat = 42, warning: CGFloat = 48, list: CGFloat = 304, failure: CGFloat = 46, footer: CGFloat = 39
    static let row: CGFloat = 40, preview: CGFloat = 264, actions: CGFloat = 240, action: CGFloat = 30, radius: CGFloat = 16
    /// 警告条与失败条都在时。
    static let tallest = head + filter + warning + list + failure + footer
}

struct HistoryPanelView: View {
    let model: HistoryPanelModel
    let field: NSTextField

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
            HStack(spacing: 7) {
                Image(systemName: "clipboard").font(.system(size: 13)).frame(width: 16).accessibilityHidden(true)
                Text("剪贴板历史").font(.system(size: 13, weight: .medium))
            }
            .padding(.leading, 9).padding(.trailing, 11).frame(height: 28)
            .background(Shade.control, in: .rect(cornerRadius: 7))
            .accessibilityAddTraits(.isHeader)
            HistoryFieldHost(field: field).frame(height: 26)
            if !model.query.isEmpty {
                Button { model.type("") } label: { Image(systemName: "xmark").font(.system(size: 12)).frame(width: 30, height: 28).contentShape(Rectangle()) }
                    .buttonStyle(.plain).help("清除搜索").accessibilityLabel("清除搜索")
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
                            .background { if isOn { RoundedRectangle(cornerRadius: 6).fill(Shade.chosen).shadow(color: .black.opacity(0.18), radius: 1.5, y: 1) } }
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).accessibilityAddTraits(isOn ? .isSelected : [])
                }
            }
            .padding(2).background(Shade.control, in: .rect(cornerRadius: 8))
            .accessibilityElement(children: .contain).accessibilityLabel("类型")
            Spacer(minLength: 0)
            Button { model.toggleFavorites() } label: {
                Image(systemName: model.onlyFavorites ? "star.fill" : "star").font(.system(size: 14)).frame(width: 34, height: 28)
                    .foregroundStyle(model.onlyFavorites ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
                    .background(model.onlyFavorites ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.clear), in: .rect(cornerRadius: 8))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain).help("只看收藏").accessibilityLabel("只看收藏").accessibilityAddTraits(model.onlyFavorites ? .isSelected : [])
        }
        .padding(.leading, 16).padding(.trailing, 12).padding(.bottom, 10).frame(height: HistoryLayout.filter, alignment: .bottom)
        .overlay(alignment: .bottom) { Divider() }
    }
    private func strip(_ warning: HistoryPanelModel.Warning) -> some View {
        HStack(spacing: 10) {
            Image(systemName: warning == .paused ? "pause" : "exclamationmark.triangle").font(.system(size: 14)).frame(width: 18).foregroundStyle(.warning).accessibilityHidden(true)
            Text(warning == .paused ? "已暂停记录" : "没有读取剪贴板的权限").font(.system(size: 13, weight: .medium))
            Spacer(minLength: 0)
            switch warning {
            case .paused: Button("继续") { model.resume() }.buttonStyle(.borderedProminent).controlSize(.large)
            case .noAccess: Button("去允许") { model.allowAccess() }.controlSize(.large)
            }
        }
        .padding(.leading, 18).padding(.trailing, 10).frame(height: HistoryLayout.warning).background(.warningFill)
    }

    // MARK: 列表

    @ViewBuilder private var content: some View {
        if let empty = model.empty {
            HStack(spacing: 12) {
                switch empty {
                case .noRecords: Text("还没有记录")
                case .noMatches: Text("没有匹配的记录"); Button("清除筛选") { model.clearFilters() }.controlSize(.large)
                case .unreadable: Text("历史读不出来"); Button { model.goToClear() } label: { Text("清除历史…").foregroundStyle(.failure) }.controlSize(.large)
                }
            }
            .font(.system(size: 14)).foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            HStack(spacing: 0) {
                list
                Divider()
                HistoryPreview(model: model).frame(width: HistoryLayout.preview)
            }
        }
    }
    private var list: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 1) {
                    ForEach(model.rows) { row in
                        HistoryRowView(row: row, isSelected: row.id == model.selection, isBroken: model.broken.contains(row.id), thumbnail: model.thumbnails[row.id], words: model.words, now: model.now)
                            .contentShape(Rectangle())
                            .simultaneousGesture(TapGesture(count: 2).onEnded { model.select(row.id); model.runSelected() })
                            .simultaneousGesture(TapGesture().onEnded { model.select(row.id) })
                            .accessibilityAction { model.select(row.id); model.runSelected() }
                            .onAppear { if row.kind == .image { model.needThumbnail(of: row.id) } }
                    }
                }.padding(.horizontal, 8)
            }
            .scrollBounceBehavior(.basedOnSize)
            .contentMargins(.vertical, 8, for: .scrollContent)
            .onChange(of: model.selection) { if let id = model.selection { proxy.scrollTo(id) } }
        }
        .accessibilityLabel("记录")
    }

    // MARK: 底部

    private func failed(_ failure: HistoryPanelModel.Failure) -> some View {
        HStack(spacing: 9) {
            Image(systemName: "exclamationmark.triangle").font(.system(size: 14)).frame(width: 17).foregroundStyle(.failure).accessibilityHidden(true)
            Text(failure.text).font(.system(size: 13))
            Spacer(minLength: 0)
            if failure.offersDelete { Button { model.deleteFailed() } label: { Text("删除这条").foregroundStyle(.failure) }.controlSize(.large) }
        }
        .padding(.leading, 14).padding(.trailing, 8).frame(height: HistoryLayout.failure).overlay(alignment: .top) { Divider() }
    }
    private var footer: some View {
        HStack(spacing: 8) {
            Spacer(minLength: 0)
            if model.selected != nil {
                HStack(spacing: 8) { KeyCap("⏎").foregroundStyle(.primary); Text("复制") }.accessibilityElement(children: .combine)
                Button { model.toggleActions() } label: {
                    HStack(spacing: 8) { KeyCap("⌘K").foregroundStyle(.primary); Text("更多动作") }.contentShape(Rectangle())
                }.buttonStyle(.plain).padding(.leading, 8)
            }
        }
        .font(.system(size: 12)).foregroundStyle(.secondary).padding(.horizontal, 16).frame(height: HistoryLayout.footer).overlay(alignment: .top) { Divider() }
    }
    private var actionList: some View {
        let actions = model.actions
        return VStack(spacing: 0) {
            ForEach(Array(actions.enumerated()), id: \.element.id) { offset, action in
                if offset > 0, action.isApart, !actions[offset - 1].isApart { Divider().padding(.horizontal, 10).padding(.vertical, 5) }
                HistoryActionRow(action: action, isSelected: offset == model.actionIndex)
                    .onHover { if $0 { model.point(at: action.id) } }
                    .onTapGesture { model.run(action) }
                    .accessibilityAction { model.run(action) }
            }
        }
        .padding(6).frame(width: HistoryLayout.actions)
        .background {
            // 底下压着列表里的字，要一层实色。
            RoundedRectangle(cornerRadius: 12).fill(Shade.menu).shadow(color: .black.opacity(0.28), radius: 20, y: 10)
            RoundedRectangle(cornerRadius: 12).strokeBorder(Color(nsColor: .separatorColor))
        }
        .accessibilityElement(children: .contain).accessibilityLabel("更多动作")
    }
}

private struct HistoryRowView: View {
    let row: HistoryRow, isSelected: Bool, isBroken: Bool, thumbnail: CGImage?, words: [String], now: Date

    var body: some View {
        HStack(spacing: 9) {
            lead.frame(width: 44)
            Text(Highlight.apply(words, to: row.title)).font(.system(size: 14)).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
            Group {
                if isBroken { Image(systemName: "exclamationmark.triangle").font(.system(size: 12)).accessibilityLabel("有文件找不到") }
                if row.isFavorite { Image(systemName: "star.fill").font(.system(size: 10.5)).accessibilityLabel("收藏") }
                Text(RowText.time(row.copiedAt, now: now)).font(.system(size: 12)).monospacedDigit().fixedSize()
            }.foregroundStyle(isSelected ? AnyShapeStyle(.white) : AnyShapeStyle(.secondary))
        }
        .foregroundStyle(isSelected ? AnyShapeStyle(Color(nsColor: .alternateSelectedControlTextColor)) : AnyShapeStyle(.primary))
        .padding(.leading, 6).padding(.trailing, 12).frame(height: HistoryLayout.row)
        .background(isSelected ? Color(nsColor: .selectedContentBackgroundColor) : .clear, in: .rect(cornerRadius: 9))
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }
    @ViewBuilder private var lead: some View {
        switch row.kind {
        case .text: Image(systemName: "text.alignleft").font(.system(size: 14)).accessibilityLabel("文本")
        case .url: Image(systemName: "link").font(.system(size: 14)).accessibilityLabel("网址")
        case .files: Image(systemName: row.isGroup ? "doc.on.doc" : "doc").font(.system(size: 14)).accessibilityLabel("文件")
        case .image:
            Group {
                if let thumbnail { Image(decorative: thumbnail, scale: 2).resizable().aspectRatio(contentMode: .fill) } else { Shade.control }
            }
            .frame(width: 44, height: 28).clipShape(.rect(cornerRadius: 4))
            .overlay { RoundedRectangle(cornerRadius: 4).strokeBorder(.black.opacity(0.16)) }
            .accessibilityLabel("图片")
        }
    }
}

private struct HistoryActionRow: View {
    let action: HistoryPanelModel.Action, isSelected: Bool
    var body: some View {
        HStack(spacing: 9) {
            Image(systemName: action.symbol).font(.system(size: 13)).frame(width: 16)
            Text(action.title).font(.system(size: 13)).lineLimit(1)
            Spacer(minLength: 0)
            if let key = action.key {
                Text(key.displayText).font(.system(size: 12)).tracking(1).foregroundStyle(isSelected ? .white : Color.secondary)
            }
        }
        .foregroundStyle(isSelected ? AnyShapeStyle(Color(nsColor: .alternateSelectedControlTextColor)) : action.isDestructive ? AnyShapeStyle(.failure) : AnyShapeStyle(.primary))
        .padding(.horizontal, 10).frame(height: HistoryLayout.action)
        .background(isSelected ? Color(nsColor: .selectedContentBackgroundColor) : .clear, in: .rect(cornerRadius: 6)).contentShape(Rectangle())
        .accessibilityElement(children: .combine).accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }
}

/// 右侧预览栏。
private struct HistoryPreview: View {
    let model: HistoryPanelModel
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let detail = model.detail {
                Group {
                    switch detail.kind {
                    case .text, .url:
                        ScrollView {
                            Text(Highlight.apply(model.words, to: detail.text)).font(.system(size: 13)).lineSpacing(5.5).textSelection(.disabled).frame(maxWidth: .infinity, alignment: .leading)
                        }.scrollBounceBehavior(.basedOnSize)
                    case .image:
                        if let image = model.image {
                            Image(decorative: image, scale: 2).resizable().aspectRatio(contentMode: .fit).clipShape(.rect(cornerRadius: 6))
                                .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(.black.opacity(0.16)) }
                                .frame(maxWidth: 227, maxHeight: 200)
                        }
                    case .files:
                        ScrollView {
                            VStack(alignment: .leading, spacing: 15) { ForEach(Array(detail.files.enumerated()), id: \.offset) { file($0.element) } }.frame(maxWidth: .infinity, alignment: .leading)
                        }.scrollBounceBehavior(.basedOnSize)
                    }
                }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: detail.kind == .image ? .leading : .topLeading)
                VStack(spacing: 7.5) {
                    fact("复制于", RowText.moment(detail.copiedAt, now: model.now))
                    if detail.kind == .text { fact("字数", "\(detail.characters)") }
                    if detail.kind == .image { fact("尺寸", "\(detail.width) × \(detail.height)"); fact("大小", RowText.size(detail.bytes)) }
                }
            }
        }
        .padding(18).frame(maxHeight: .infinity, alignment: .top)
    }
    private func fact(_ label: String, _ value: String) -> some View {
        HStack(spacing: 12) {
            Text(label).foregroundStyle(.secondary)
            Spacer(minLength: 0)
            Text(value).lineLimit(1)
        }.font(.system(size: 12)).accessibilityElement(children: .combine)
    }
    private func file(_ url: URL) -> some View {
        let isMissing = model.missing.contains(url)
        return HStack(spacing: 9) {
            Image(systemName: isMissing ? "exclamationmark.triangle" : "doc").font(.system(size: 14)).frame(width: 18).foregroundStyle(isMissing ? AnyShapeStyle(.warning) : AnyShapeStyle(.primary)).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(url.lastPathComponent).font(.system(size: 13)).lineLimit(1).truncationMode(.middle)
                Text(isMissing ? "找不到原文件" : RowText.place(of: url)).font(.system(size: 12)).lineLimit(1).foregroundStyle(isMissing ? AnyShapeStyle(.warning) : AnyShapeStyle(.secondary))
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
/// 画板里的三种底色；`Look` 没有公开对应的。
private enum Shade {
    static let control = color(0xECECEA, 0x39393C), chosen = color(0xFFFFFF, 0x55555A), menu = color(0xFAFAF9, 0x262628)
    private static func color(_ light: UInt32, _ dark: UInt32) -> Color {
        func solid(_ hex: UInt32) -> NSColor { NSColor(srgbRed: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: 1) }
        let (light, dark) = (solid(light), solid(dark))
        return Color(nsColor: NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light })
    }
}
/// 输入框由面板持有：聚焦、按键与输入法都直接走 AppKit。
private struct HistoryFieldHost: NSViewRepresentable {
    let field: NSTextField
    func makeNSView(context: Context) -> NSTextField { field }
    func updateNSView(_ view: NSTextField, context: Context) {}
}
