import KeyDirectory
import Look
import SwiftUI
import Words

/// 底栏：左边一次只写一样，右边是选中行的去处或右边还没看到的几组，最右是「按键查找」。按住显示时只有左边一句。
struct MapFooter: View {
    let model: MapModel, field: NSTextField

    var body: some View {
        HStack(spacing: 10) {
            ZStack(alignment: .leading) {
                if !model.isHeld { finder }
                status
            }.layoutPriority(1)
            Spacer(minLength: 0)
            if !model.isHeld { right.fixedSize() }
            if model.canListen { ListenButton(isOn: model.isListening) { if model.isListening { model.stopListening() } else { model.listen() } } }
        }
        .font(.system(size: 12)).foregroundStyle(.quiet).lineLimit(1)
        .padding(.leading, 18).padding(.trailing, 14).frame(height: SheetLayout.footer)
        .overlay(alignment: .top) { Divider() }
    }

    // MARK: 左边

    /// 一直在，没有字时只是看不见：移出再放回会丢焦点、断组词。
    private var finder: some View {
        let hasText = !model.draft.isEmpty && !model.isListening
        return HStack(spacing: 0) {
            if let key = model.key, !model.isListening { KeyBlock(key: key) { model.type("") }.padding(.trailing, 10) }
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").font(.system(size: 12)).accessibilityHidden(true)
                // 框自己的宽不变，露出来的底跟着字走：边打边改宽，已经滚过去的字回不来。
                FieldHost(field: field).frame(width: Self.widest, height: 17).frame(width: fieldWidth, alignment: .leading).accessibilityHidden(model.isListening)
            }
            .padding(.horizontal, 9).frame(height: 24).background(.control, in: .rect(cornerRadius: 7))
            .fixedSize().frame(width: hasText ? nil : 0, alignment: .leading).opacity(hasText ? 1 : 0).padding(.trailing, hasText ? 10 : 0)
            if case .finding(let result) = model.status { Text(result) }
        }
    }
    private static let widest: CGFloat = 240
    private var fieldWidth: CGFloat {
        min(Self.widest, (model.draft as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: MapView.fieldFont)]).width.rounded(.up) + 6)
    }

    @ViewBuilder private var status: some View {
        switch model.status {
        case .held: Text(tr("松开收起"))
        case .finding: EmptyView()
        case .listening:
            HStack(spacing: 12) { Text(tr("按下组合键")).foregroundStyle(Color.primary); Text(tr("Esc 取消")) }
        case .reading(let app):
            HStack(spacing: 8) { ProgressView().controlSize(.mini); Text(tr("正在读取「\(app)」的菜单")) }.accessibilityElement(children: .combine)
        case .unfinished(let app):
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.triangle").font(.system(size: 13)).foregroundStyle(.warning).accessibilityHidden(true)
                Text(tr("没读完「\(app)」的菜单")).foregroundStyle(Color.primary)
                Button { model.retry() } label: { Text(tr("重试")).font(.system(size: 12)).foregroundStyle(Color.primary) }.help(MapComponent.retryKey.displayText)
            }
        case .reason(let reason): Text(reason)
        case .conflicts(let count):
            Button { model.selectConflict() } label: {
                HStack(spacing: 8) { Image(systemName: "exclamationmark.triangle").font(.system(size: 13)).accessibilityHidden(true); Text(tr("\(count) 个快捷键没生效")).fontWeight(.medium) }
                    .frame(height: 28).contentShape(Rectangle())
            }.buttonStyle(.plain).foregroundStyle(.warning)
        case .hint: Text(tr("打字查找"))
        }
    }

    // MARK: 右边

    @ViewBuilder private var right: some View {
        if let destination = model.destination {
            Button { model.go() } label: {
                HStack(spacing: 8) { KeyCap("⏎").foregroundStyle(Color.primary); Text(destination.title) }.contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityLabel(destination.title)
        } else if let more = model.more {
            Button { model.showMore() } label: {
                HStack(spacing: 6) { Text(more); Image(systemName: "chevron.right").font(.system(size: 10, weight: .medium)).accessibilityHidden(true) }.frame(height: 28).contentShape(Rectangle())
            }.buttonStyle(.plain)
        }
    }
}

/// 「按键查找」收到的键，整块的。
private struct KeyBlock: View {
    let key: Keystroke, clear: () -> Void
    var body: some View {
        HStack(spacing: 6) {
            Text(key.plainText).font(.system(size: 13)).tracking(1).foregroundStyle(Color.primary).fixedSize().accessibilityLabel(key.spokenText)
            Button(action: clear) { Image(systemName: "xmark").font(.system(size: 9, weight: .medium)).frame(width: 16, height: 24).contentShape(Rectangle()) }
                .buttonStyle(.plain).help(tr("清除这个键")).accessibilityLabel(tr("清除这个键"))
        }
        .padding(.leading, 9).padding(.trailing, 4).frame(height: 24).background(.control, in: .rect(cornerRadius: 7))
    }
}
private struct ListenButton: View {
    let isOn: Bool, toggle: () -> Void
    var body: some View {
        Button(action: toggle) {
            Image(systemName: "keyboard").font(.system(size: 14)).frame(width: 34, height: 28)
                .foregroundStyle(isOn ? Color(nsColor: .alternateSelectedControlTextColor) : .primary)
                .background(isOn ? Color(nsColor: .selectedContentBackgroundColor) : .clear, in: .rect(cornerRadius: 8)).contentShape(Rectangle())
        }
        .buttonStyle(.plain).help(tr("按键查找")).accessibilityLabel(tr("按键查找")).accessibilityAddTraits(isOn ? [.isToggle, .isSelected] : .isToggle)
    }
}
/// 输入框由面板持有：聚焦、按键与输入法都直接走 AppKit，不经 SwiftUI 的焦点系统。
private struct FieldHost: NSViewRepresentable {
    let field: NSTextField
    func makeNSView(context: Context) -> NSTextField { field }
    func updateNSView(_ view: NSTextField, context: Context) {}
}
