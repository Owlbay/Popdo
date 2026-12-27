import KeyDirectory
import Look
import SwiftUI
import Words

struct MapView: View {
    let model: MapModel
    let field: NSTextField
    @State private var position = ScrollPosition()

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 13) {
                Image(systemName: "magnifyingglass").font(.system(size: 18)).frame(width: 22).foregroundStyle(.quiet).accessibilityHidden(true)
                if let key = model.key, !model.isListening { KeyBlock(key: key) { model.type("") } }
                // 等按键时只是看不见：移出再放回会丢焦点。
                FieldHost(field: field, placeholder: model.key == nil ? tr("动作或按键") : "").frame(height: 28).opacity(model.isListening ? 0 : 1).accessibilityHidden(model.isListening)
                    .overlay(alignment: .leading) {
                        if model.isListening { Text(tr("按下组合键")).font(.system(size: 22)).foregroundStyle(.quiet).fixedSize() }
                    }
                if model.isListening { Text(tr("Esc 取消")).font(.system(size: 13)).foregroundStyle(.quiet).fixedSize() }
                if model.canListen { ListenButton(isOn: model.isListening) { if model.isListening { model.stopListening() } else { model.listen() } } }
            }
            .padding(.horizontal, 20).frame(height: MapLayout.input)
            content.frame(maxWidth: .infinity).frame(height: model.listHeight).overlay(alignment: .top) { Divider() }
            if model.hasFooter { footer }
        }
        .frame(width: MapLayout.width, height: model.height)
    }

    @ViewBuilder private var content: some View {
        if let message = model.message {
            VStack(spacing: 9) {
                Text(message.title).font(.system(size: 14))
                if let detail = message.detail { Text(detail).font(.system(size: 12)) }
            }.foregroundStyle(.quiet).accessibilityElement(children: .combine)
        } else {
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(model.items) { item in
                        ItemView(item: item, isSelected: item.id == model.selection, appIcon: model.front?.icon) { select(item) } run: { select(item); model.go() }
                            .frame(height: item.height, alignment: .top)
                    }
                }
                .padding(MapLayout.padding)
                .frame(height: model.contentHeight, alignment: .top)   // 高度全是定数，滚到哪里模型算得准
            }
            .scrollPosition($position)
            .scrollBounceBehavior(.basedOnSize)
            .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y + $0.contentInsets.top } action: { _, y in model.scrolled(to: y) }
            .onChange(of: model.scroll) { position.scrollTo(y: model.scroll.y) }
            .accessibilityLabel(tr("快捷键"))
        }
    }
    private func select(_ item: MapItem) {
        if case .title = item.body { if let group = item.group { model.toggle(group) } } else { model.select(item.id) }
    }

    private var footer: some View {
        HStack(spacing: 8) {
            if let name = model.unfinished {
                Image(systemName: "exclamationmark.triangle").font(.system(size: 13)).foregroundStyle(.warning).accessibilityHidden(true)
                Text(tr("没读完「\(name)」的菜单")).foregroundStyle(Color.primary).lineLimit(1)
                Button { model.retry() } label: { Text(tr("重试")).font(.system(size: 12)).foregroundStyle(Color.primary) }.help(MapComponent.retryKey.displayText)
            }
            Spacer(minLength: 0)
            if let destination = model.destination {
                Button { model.go() } label: {
                    HStack(spacing: 8) { KeyCap("⏎").foregroundStyle(Color.primary); Text(destination.title) }.contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityLabel(destination.title)
            }
        }
        .font(.system(size: 12)).foregroundStyle(.quiet).padding(.horizontal, 16).frame(height: MapLayout.footer)
        .overlay(alignment: .top) { Divider() }
    }
}

private struct ItemView: View {
    let item: MapItem, isSelected: Bool, appIcon: NSImage?
    let select: () -> Void, run: () -> Void

    var body: some View {
        switch item.body {
        case .title(let name, let count, let isOpen, let isReading): title(name, count, isOpen, isReading)
        case .row(let row, let edges):
            RowView(row: row, isSelected: isSelected, appIcon: appIcon, select: select, run: run)
                .background(edges == nil ? .clear : .warningFill, in: .rect(cornerRadii: corners(edges ?? [])))
        case .tail:
            Text(MapList.blind).font(.system(size: 12)).foregroundStyle(.quiet)
                .frame(maxWidth: .infinity, minHeight: MapLayout.tail, alignment: .leading).padding(.leading, 38)
        }
    }
    private func corners(_ edges: MapItem.Edges) -> RectangleCornerRadii {
        let top: CGFloat = edges.contains(.top) ? 9 : 0, bottom: CGFloat = edges.contains(.bottom) ? 9 : 0
        return RectangleCornerRadii(topLeading: top, bottomLeading: bottom, bottomTrailing: bottom, topTrailing: top)
    }
    @ViewBuilder private func title(_ name: String, _ count: Int?, _ isOpen: Bool, _ isReading: Bool) -> some View {
        let isConflict = item.group == .conflict, spoken = MapList.spoken([name] + (count.map { [String($0)] } ?? []))
        let row = HStack(spacing: 10) {
            Image(systemName: isConflict ? "exclamationmark.triangle" : isOpen ? "chevron.down" : "chevron.right").font(.system(size: isConflict ? 12 : 9, weight: isConflict ? .regular : .medium)).frame(width: 16)
            if item.group == .app, let appIcon { Image(nsImage: appIcon).resizable().frame(width: 16, height: 16) }
            Text(name).fontWeight(.medium).lineLimit(1)
            if let count { Text("\(count)").monospacedDigit().tinted(isSelected, .quiet) }
            Spacer(minLength: 0)
            if isReading { ProgressView().controlSize(.small).scaleEffect(0.875).frame(width: 14, height: 14) }
        }
        .font(.system(size: 12))
        .foregroundStyle(isSelected ? .selectedText : isConflict ? .warning : .quiet)
        .padding(EdgeInsets(top: 0, leading: 12, bottom: 0, trailing: 10)).frame(height: MapLayout.title)
        .picked(isSelected)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(isReading ? tr("\(spoken)，正在读取") : spoken)
        .accessibilityAddTraits(isSelected ? [.isHeader, .isSelected] : .isHeader)
        if isConflict { row } else { row.onTapGesture(perform: select).accessibilityValue(isOpen ? tr("已展开") : tr("已收起")).accessibilityAction(.default, select) }
    }
}

private struct RowView: View {
    let row: MapRow, isSelected: Bool, appIcon: NSImage?
    let select: () -> Void, run: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            icon.frame(width: 16, height: 16)
            RowText(row: row, isSelected: isSelected)
            Spacer(minLength: 0)
            if let reason = row.reason {
                HStack(spacing: 5) {
                    if row.isConflict { Image(systemName: "exclamationmark.triangle").font(.system(size: 12)) }
                    ViewThatFits(in: .horizontal) {
                        Text(reason).lineLimit(1)
                        Text(reason).lineLimit(2).multilineTextAlignment(.trailing).frame(minWidth: narrowest(reason), alignment: .trailing)
                    }
                    .font(.system(size: 12, weight: row.isConflict ? .medium : .regular)).help(reason)
                }
                .foregroundStyle(isSelected ? .selectedText : row.isConflict ? .warning : .quiet).layoutPriority(1)
            }
            ForEach(row.keys, id: \.self) { key in
                if isSelected { PickedCap(text: key.plainText) } else { KeyCap(key.plainText).foregroundStyle(Color.primary).opacity(row.isCapDimmed ? 0.55 : 1) }
            }
        }
        .tinted(isSelected, row.isDimmed ? .quiet : .primary)
        .padding(EdgeInsets(top: 0, leading: 12, bottom: 0, trailing: 10)).frame(height: MapLayout.row)
        .picked(isSelected)
        // 单击选中，双击前往，与搜索面板相同。
        .simultaneousGesture(TapGesture(count: 2).onEnded(run)).simultaneousGesture(TapGesture().onEnded(select))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(row.spoken)
        .accessibilityValue(row.detail)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction(.default, run)
    }
    /// 放不下时名称写全，原因折成两行。名称再长（别的应用的菜单项）也给原因留这么宽，短的原因按它自己的宽。
    private func narrowest(_ reason: String) -> CGFloat {
        min(150, (reason as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 12, weight: row.isConflict ? .medium : .regular)]).width.rounded(.up) + 1)
    }
    @ViewBuilder private var icon: some View {
        switch row.icon {
        case .symbol(let name): Image(systemName: name).font(.system(size: 13)).tinted(isSelected, .quiet)
        case .app: if let appIcon { Image(nsImage: appIcon).resizable() } else { Color.clear }
        case .none: Color.clear
        }
    }
}
/// 一行里的名称与第二段字，两段各自排进那一行。单独一个视图：行上的旁白把悬停说明盖住了，测试从这里看。
struct RowText: View {
    let row: MapRow, isSelected: Bool
    var body: some View {
        // 名称太长时第二段只剩一点，悬在哪一段上都给两段的全文。
        Text(row.title).font(.system(size: 13)).lineLimit(1).help(row.hint).layoutPriority(2)
        if !row.detail.isEmpty {
            // 剩下的地方写不出几个字时整段不画，不露半个字。
            let detail = Text(row.detail).font(.system(size: 12)).tinted(isSelected, .quiet).opacity(isSelected ? 0.82 : 1).lineLimit(1).help(row.hint)
            ViewThatFits(in: .horizontal) { detail; detail.frame(minWidth: 40, idealWidth: 40, maxWidth: .infinity, alignment: .leading); Color.clear.frame(width: 0, height: 0) }
        }
    }
}
/// 「按键查找」收到的键，整块的。
private struct KeyBlock: View {
    let key: Keystroke, clear: () -> Void
    var body: some View {
        HStack(spacing: 8) {
            Text(key.plainText).font(.system(size: 17)).tracking(2).lineLimit(1).fixedSize().accessibilityLabel(key.spokenText)
            Button(action: clear) { Image(systemName: "xmark").font(.system(size: 9, weight: .medium)).frame(width: 16, height: 30).contentShape(Rectangle()) }
                .buttonStyle(.plain).foregroundStyle(.quiet).help(tr("清除这个键")).accessibilityLabel(tr("清除这个键"))
        }
        .padding(.leading, 11).padding(.trailing, 4).frame(height: 30)
        .background(.control, in: .rect(cornerRadius: 8)).padding(.trailing, 2)
    }
}
private struct ListenButton: View {
    let isOn: Bool, toggle: () -> Void
    var body: some View {
        Button(action: toggle) {
            Image(systemName: "keyboard").font(.system(size: 13)).frame(width: 34, height: 28)
                .foregroundStyle(isOn ? .selectedText : Color.primary)
                .background(isOn ? Color(nsColor: .selectedContentBackgroundColor) : .clear, in: .rect(cornerRadius: 8)).contentShape(Rectangle())
        }
        .buttonStyle(.plain).help(tr("按键查找")).accessibilityLabel(tr("按键查找")).accessibilityAddTraits(isOn ? [.isToggle, .isSelected] : .isToggle)
    }
}
extension Keystroke {
    /// 地球仪用单色的字形，跟着文字变色；不加这一位系统会画成彩色表情。
    @MainActor fileprivate var plainText: String { displayText.replacingOccurrences(of: "🌐", with: "🌐\u{FE0E}") }
}
/// 选中行上的键帽：底是半透明的选中文字色。
private struct PickedCap: View {
    let text: String
    var body: some View {
        Text(text).font(.system(size: 12)).tracking(1).lineLimit(1).fixedSize().padding(.horizontal, 8).frame(height: 22)
            .background(.selectedText.opacity(0.18), in: .rect(cornerRadius: 6)).overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(.selectedText.opacity(0.5)) }
    }
}

extension ShapeStyle where Self == Color { fileprivate static var selectedText: Color { Color(nsColor: .alternateSelectedControlTextColor) } }
extension View {
    /// 选中时一律用系统的选中文字色。
    fileprivate func tinted(_ isSelected: Bool, _ color: Color) -> some View { foregroundStyle(isSelected ? .selectedText : color) }
    fileprivate func picked(_ isSelected: Bool) -> some View {
        background(isSelected ? Color(nsColor: .selectedContentBackgroundColor) : .clear, in: .rect(cornerRadius: 9)).contentShape(Rectangle())
    }
}
/// 查找框由面板持有：聚焦、按键与输入法都直接走 AppKit，不经 SwiftUI 的焦点系统。
private struct FieldHost: NSViewRepresentable {
    let field: NSTextField, placeholder: String
    func makeNSView(context: Context) -> NSTextField { field }
    func updateNSView(_ view: NSTextField, context: Context) { view.setPlaceholder(placeholder) }
}
