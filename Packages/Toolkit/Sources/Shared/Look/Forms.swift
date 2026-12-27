import AppKit
import SwiftUI

/// 挂在窗口上的一张表单：标题、若干行、底部一排按钮。
public struct FormSheet<Content: View, Footer: View>: View {
    private let title: String, width: CGFloat, content: Content, footer: Footer
    @State private var labelWidth = FieldLabelWidth.defaultValue
    public init(_ title: String, width: CGFloat = 350, @ViewBuilder content: () -> Content, @ViewBuilder footer: () -> Footer) {
        self.title = title; self.width = width; self.content = content(); self.footer = footer()
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(title).font(.system(size: 15, weight: .semibold)).lineLimit(1).accessibilityAddTraits(.isHeader)
            VStack(alignment: .leading, spacing: 12) { content }.environment(\.fieldLabelWidth, labelWidth)
            HStack(spacing: 8) { footer }.controlSize(.large).padding(.top, 2)
        }
        .padding(20)
        .frame(width: width)
        .onPreferenceChange(FieldLabelWidth.self) { [$labelWidth] in $labelWidth.wrappedValue = $0 }
    }
}
/// 标签列的宽：至少 60，同一张表单里随最长的那个标签。
private struct FieldLabelWidth: PreferenceKey {
    static let defaultValue: CGFloat = 60
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}
extension EnvironmentValues { @Entry fileprivate var fieldLabelWidth = FieldLabelWidth.defaultValue }

/// 表单里的一行：右对齐的标签、控件，下面可以有一句原因或说明。
public struct FieldRow<Content: View>: View {
    private let label: String, failure: String?, note: String?, content: Content
    @Environment(\.fieldLabelWidth) private var labelWidth
    /// `failure` 与 `note` 都有时只写 `failure`。
    public init(_ label: String, failure: String? = nil, note: String? = nil, @ViewBuilder content: () -> Content) {
        self.label = label; self.failure = failure; self.note = note; self.content = content()
    }

    public var body: some View {
        HStack(alignment: .top, spacing: 12) {
            // 控件自己带旁白名，标签不再念一遍。
            Text(label).font(.system(size: 13)).foregroundStyle(.quiet).lineLimit(1).frame(width: labelWidth, height: 28, alignment: .trailing).accessibilityHidden(true)
                .preference(key: FieldLabelWidth.self, value: ceil((label as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 13)]).width))
            VStack(alignment: .leading, spacing: 6) {
                content.controlSize(.large).frame(minHeight: 28)
                if let failure { FieldFailure(failure) } else if let note { Text(note).font(.system(size: 12)).foregroundStyle(.quiet) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
/// 控件下面的一句原因，长了折行。
public struct FieldFailure: View {
    private let text: String
    public init(_ text: String) { self.text = text }

    public var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            Image(systemName: "exclamationmark.triangle").accessibilityHidden(true)
            Text(text).fixedSize(horizontal: false, vertical: true)
        }.font(.system(size: 12)).foregroundStyle(.failure)
    }
}
extension View {
    /// 出错的那一格描红框。
    public func failedField(_ isFailed: Bool) -> some View {
        overlay { if isFailed { RoundedRectangle(cornerRadius: 7).inset(by: -1).strokeBorder(.failure, lineWidth: 2).allowsHitTesting(false) } }
    }
}

/// 弹出菜单里的一项。
public struct ChoiceItem<ID: Hashable>: Equatable {
    public var id: ID, title: String, symbol: String?
    /// 写在右侧的状态或不能选的原因。
    public var note: String?
    public var isEnabled: Bool
    public init(_ id: ID, _ title: String, symbol: String? = nil, note: String? = nil, isEnabled: Bool = true) {
        self.id = id; self.title = title; self.symbol = symbol; self.note = note; self.isEnabled = isEnabled
    }
}
/// 系统的弹出菜单，每一项右侧可以写一小段状态，不能选的灰显；正选着的那一项例外，再选它不算。SwiftUI 的 `Picker` 做不到单独停用一项。
public struct ChoiceMenu<ID: Hashable>: NSViewRepresentable {
    /// 分隔线之后的一个命令，如「手动填写…」。
    public struct Command {
        var title: String, run: () -> Void
        public init(_ title: String, run: @escaping () -> Void) { self.title = title; self.run = run }
    }
    private let name: String, items: [ChoiceItem<ID>], selection: ID?, placeholder: String, command: Command?, choose: (ID) -> Void
    /// - Parameters:
    ///   - name: 旁白名。
    ///   - placeholder: 什么都没选时按钮上的字。
    ///   - choose: 重选当前这一项也会调用，除非它已经不能选了。没有采纳时，按钮回到 `selection`。
    public init(_ name: String, _ items: [ChoiceItem<ID>], selection: ID?, placeholder: String = "", command: Command? = nil, choose: @escaping (ID) -> Void) {
        self.name = name; self.items = items; self.selection = selection; self.placeholder = placeholder; self.command = command; self.choose = choose
    }

    public func makeNSView(context: Context) -> ChoiceButton { ChoiceButton() }
    public func updateNSView(_ button: ChoiceButton, context: Context) {
        button.isEnabled = context.environment.isEnabled
        button.font = .systemFont(ofSize: 13)
        button.setAccessibilityLabel(name)
        button.pick = { [items, choose] in choose(items[$0].id) }
        button.command = command?.run
        button.show(items.map { .init(title: $0.title, symbol: $0.symbol, note: $0.note, isEnabled: $0.isEnabled) },
                    selected: items.firstIndex { $0.id == selection }, placeholder: placeholder, command: command?.title)
    }
}
public final class ChoiceButton: NSPopUpButton {
    struct Row: Equatable { var title: String, symbol: String?, note: String?, isEnabled: Bool }
    fileprivate(set) var pick: (Int) -> Void = { _ in }, command: (() -> Void)?
    private var shown: (rows: [Row], placeholder: String, command: String?) = ([], "", nil)
    private var chosen: Int?

    init() {
        super.init(frame: .zero, pullsDown: false)
        autoenablesItems = false
        (cell as? NSPopUpButtonCell)?.lineBreakMode = .byTruncatingTail
        target = self; action = #selector(changed)
        setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
    /// 不依赖系统的「键盘导航」设置，Tab 就能到。
    public override var acceptsFirstResponder: Bool { isEnabled }
    public override var canBecomeKeyView: Bool { isEnabled && window != nil && !isHiddenOrHasHiddenAncestor }

    func show(_ rows: [Row], selected: Int?, placeholder: String, command: String?) {
        chosen = selected
        // 内容没变就不重造，免得正打开着的菜单被换掉。
        if shown.rows != rows || shown.placeholder != placeholder || shown.command != command || menu?.items.isEmpty != false {
            shown = (rows, placeholder, command)
            removeAllItems()
            // 直接往菜单里加：`addItem(withTitle:)` 会删掉同名的那一项。
            let blank = NSMenuItem(title: placeholder, action: nil, keyEquivalent: "")
            blank.isHidden = true; blank.tag = -1
            menu?.addItem(blank)
            for (index, row) in rows.enumerated() {
                let item = NSMenuItem(title: row.title, action: nil, keyEquivalent: "")
                item.tag = index
                item.badge = row.note.map { NSMenuItemBadge(string: $0) }
                if let symbol = row.symbol {
                    item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?.withSymbolConfiguration(.preferringMonochrome())
                    if #available(macOS 27, *) { item.preferredImageVisibility = .visible }   // 不写的话系统默认藏起菜单图标
                }
                menu?.addItem(item)
            }
            if let command {
                menu?.addItem(.separator())
                let item = NSMenuItem(title: command, action: nil, keyEquivalent: "")
                item.tag = -2
                menu?.addItem(item)
            }
        }
        // 正选着的停用了，系统会把按钮上的名称也画灰，像是整个按钮不能用。分隔线的 `tag` 也是 0，不是第一项。
        for item in itemArray where item.tag >= 0 && !item.isSeparatorItem { item.isEnabled = rows[item.tag].isEnabled || item.tag == selected }
        revert()
    }
    private func revert() { selectItem(withTag: chosen ?? -1); invalidateIntrinsicContentSize() }
    /// 系统按最宽的一项留宽，这里只按选中的那一项，右对齐的几个才照画板贴着字。
    public override var intrinsicContentSize: NSSize {
        func width(_ item: NSMenuItem) -> CGFloat { (item.title as NSString).size(withAttributes: [.font: font ?? .systemFont(ofSize: 13)]).width + (item.image.map { $0.size.width + 4 } ?? 0) }
        var size = super.intrinsicContentSize
        if let selectedItem { size.width += ceil(width(selectedItem) - (itemArray.map(width).max() ?? 0)) }
        return size
    }
    @objc private func changed() {
        let tag = selectedTag()
        revert()   // 采纳与否由使用方定，采纳了会再调 `show`
        if tag == -2 { command?() } else if tag >= 0, shown.rows[tag].isEnabled { pick(tag) }
    }
}
