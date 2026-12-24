import AppKit
import Look
import SwiftUI

/// 设置的左侧栏：查找框、筛选、页面列表。
struct SidebarView: View {
    let model: SidebarModel
    @FocusState private var isListFocused: Bool
    @State private var isFinding = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            findBox.padding(EdgeInsets(top: 44, leading: 12, bottom: 0, trailing: 13))
            if model.filter != .all { filterTag.padding(EdgeInsets(top: 0, leading: 12, bottom: 0, trailing: 13)) }
            let rows = model.rows
            // 空了也留着列表：它有焦点时拿掉，焦点会掉到窗口上，Esc 和方向键都没反应；刚放回来时又接不住焦点。
            list(rows).overlay(alignment: .top) { if rows.isEmpty { empty } }
        }
        .frame(width: 184)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Color(nsColor: .sidebar))
        .overlay(alignment: .trailing) { Divider() }
        .onExitCommand { _ = model.clearStep() }
        .onChange(of: model.listRequests) { isListFocused = true }
    }

    private var findBox: some View {
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass").font(.system(size: 12)).frame(width: 14).foregroundStyle(.secondary).accessibilityHidden(true)
            FindField(model: model, isEditing: $isFinding) { enterList() }
            FilterButton(model: model).frame(width: 20, height: 20)
        }
        .padding(EdgeInsets(top: 0, leading: 9, bottom: 0, trailing: 6))
        .frame(height: 28)
        .background(Color(nsColor: .findBox), in: .rect(cornerRadius: 7))
        .overlay { if isFinding { RoundedRectangle(cornerRadius: 9).stroke(.tint, lineWidth: 2).padding(-1) } }
    }
    private var filterTag: some View {
        Button { model.filter = .all } label: {
            HStack(spacing: 0) {
                Text(model.filter.rawValue).font(.system(size: 12, weight: .medium))
                Spacer(minLength: 0)
                Image(systemName: "xmark").font(.system(size: 10)).frame(width: 20, height: 20)
            }
            .padding(EdgeInsets(top: 14, leading: 10, bottom: 0, trailing: 4)).frame(height: 26)   // 列表自己在顶上还留了 10
            .foregroundStyle(.secondary).contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("取消筛选：\(model.filter.rawValue)")
    }
    private var empty: some View {
        VStack(spacing: 10) {
            Text("没有结果").font(.system(size: 13)).foregroundStyle(.secondary)
            Button("清除") { model.clear(); model.focusList() }
        }.frame(maxWidth: .infinity).padding(.top, 24)
    }

    private func list(_ rows: [SidebarRow]) -> some View {
        List(selection: Binding(get: { model.selection }, set: { if let id = $0 { model.select(id) } })) {
            let selection = model.selection, general = rows.filter { $0.entry.section == .general }
            ForEach(general) { SidebarRowView(row: $0, isSelected: selection == $0.id) }
            if !model.isSearching, !general.isEmpty, general.count < rows.count {
                Divider().frame(height: 17).listRowInsets(EdgeInsets(top: 0, leading: 4, bottom: 0, trailing: 5)).selectionDisabled().accessibilityHidden(true)
            }
            ForEach(rows.dropFirst(general.count)) { SidebarRowView(row: $0, isSelected: selection == $0.id) }
        }
        .listStyle(.sidebar)
        .scrollContentBackground(.hidden)
        .environment(\.defaultMinListRowHeight, 1).environment(\.sidebarRowSize, .small)   // 分隔线那一行比列表默认的矮
        .focused($isListFocused)
        .accessibilityLabel("设置分类")
    }
    /// 从查找框进列表。停着的页不在结果里时，直接去第一条。
    private func enterList() {
        guard let first = model.rows.first else { return }
        if model.selection == nil { model.select(first.id) }
        isListFocused = true
    }
}

private struct SidebarRowView: View {
    let row: SidebarRow, isSelected: Bool
    @Environment(\.appearsActive) private var isActive
    var body: some View {
        HStack(spacing: 9) {
            if case .page = row.id {
                Image(systemName: row.entry.symbol).font(.system(size: 13)).frame(width: 17)
                Text(row.title)
                Spacer(minLength: 0)
                if row.entry.needsAttention {
                    Image(systemName: "exclamationmark.triangle").font(.system(size: 11, weight: .medium)).frame(width: 14)
                        .foregroundStyle(isSelected ? titleColor : .warning)
                }
            } else {
                Text(row.title).padding(.leading, 26)
            }
        }
        .font(.system(size: 13)).lineLimit(1)
        .foregroundStyle(titleColor)
        .frame(height: isPage ? 30 : 28).padding(.vertical, 1)
        .listRowInsets(EdgeInsets(top: 0, leading: 6, bottom: 0, trailing: 7))
        .listRowBackground(highlight.opacity(isSelected ? 1 : 0))   // 一直在：换页时才加上的会被系统的选中底盖住，浅色下看不见字
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
    }
    private var titleColor: Color {
        if isSelected { return isActive ? Color(nsColor: .alternateSelectedControlTextColor) : .primary }
        return row.entry.isDimmed ? .secondary : .primary
    }
    /// 盖住系统画的选中底：列表没有焦点时它换成半透明材质，透出窗口后面的桌面。正在查找时也要看得出停在哪一页（画板 BaseFilterFind）。
    private var highlight: some View {
        RoundedRectangle(cornerRadius: 7).fill(Color(nsColor: isActive ? .selectedContentBackgroundColor : .unemphasizedSelectedContentBackgroundColor))
            .padding(EdgeInsets(top: 1, leading: 12, bottom: 1, trailing: 13)).background(Color(nsColor: .sidebar))
    }
    private var isPage: Bool { if case .page = row.id { true } else { false } }
    private var spoken: String {
        guard isPage else { return row.title }
        return ([row.title] + (row.entry.isDimmed ? ["已关闭"] : []) + (row.entry.needsAttention ? ["需要处理"] : [])).joined(separator: "，")
    }
}

/// 查找框里的输入。用 AppKit 的：要能判断输入法是否正在组词，组词时方向键、回车、Esc 都属于候选框。
private struct FindField: NSViewRepresentable {
    let model: SidebarModel
    @Binding var isEditing: Bool
    /// 下箭头、回车：去列表。
    let leave: () -> Void

    func makeNSView(context: Context) -> NSTextField {
        let field = Field()
        field.isBordered = false; field.drawsBackground = false; field.focusRingType = .none
        field.font = .systemFont(ofSize: 13)
        field.placeholderAttributedString = NSAttributedString(string: "查找", attributes: [.font: NSFont.systemFont(ofSize: 13), .foregroundColor: NSColor.secondaryLabelColor])
        field.setAccessibilityLabel("查找"); field.cell?.setAccessibilityLabel("查找")   // 旁白读的是 cell
        field.setAccessibilitySubrole(.searchField)
        field.cell?.isScrollable = true
        field.delegate = context.coordinator
        field.onFocus = { [coordinator = context.coordinator] in coordinator.parent.isEditing = true }
        return field
    }
    func updateNSView(_ field: NSTextField, context: Context) {
        context.coordinator.parent = self
        // 不同时是别处清空了查找词。组词时例外：没选完的拼音还没进查找词，写回去会打断组词。
        if field.stringValue != model.query, (field.currentEditor() as? NSTextView)?.hasMarkedText() != true { field.stringValue = model.query }
        if context.coordinator.handled != model.findRequests {
            context.coordinator.handled = model.findRequests
            Task { field.window?.makeFirstResponder(field) }   // 更新途中改不了 `isEditing`
        }
    }
    func makeCoordinator() -> Coordinator { Coordinator(self) }

    private final class Field: NSTextField {
        var onFocus: () -> Void = {}
        override func becomeFirstResponder() -> Bool {
            guard super.becomeFirstResponder() else { return false }
            onFocus()
            return true
        }
    }
    @MainActor final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: FindField
        var handled: Int
        init(_ parent: FindField) { self.parent = parent; handled = parent.model.findRequests }
        func controlTextDidChange(_ notification: Notification) {
            if let field = notification.object as? NSTextField { parent.model.query = field.stringValue }
        }
        func controlTextDidEndEditing(_ notification: Notification) { parent.isEditing = false }
        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            if textView.hasMarkedText() { return false }
            switch selector {
            case #selector(NSResponder.moveDown(_:)), #selector(NSResponder.insertNewline(_:)): parent.leave()
            case #selector(NSResponder.cancelOperation(_:)): return parent.model.clearStep()
            default: return false
            }
            return true
        }
    }
}

/// 查找框里的筛选按钮，点开是系统菜单。
private struct FilterButton: NSViewRepresentable {
    let model: SidebarModel
    func makeNSView(context: Context) -> Button { Button(model: model) }
    func updateNSView(_ button: Button, context: Context) { button.show(model.filter) }

    final class Button: NSButton {
        private let model: SidebarModel
        init(model: SidebarModel) {
            self.model = model
            super.init(frame: .zero)
            isBordered = false; imagePosition = .imageOnly; focusRingType = .exterior
            image = NSImage(systemSymbolName: "line.3.horizontal.decrease", accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(pointSize: 11, weight: .regular))
            target = self; action = #selector(open)
            show(model.filter)
        }
        @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
        /// 不依赖系统的「键盘导航」设置，Tab 就能到，空格打开。
        override var acceptsFirstResponder: Bool { true }
        override var canBecomeKeyView: Bool { window != nil && !isHiddenOrHasHiddenAncestor }

        func show(_ filter: SidebarModel.Filter) {
            let isOn = filter != .all
            contentTintColor = isOn ? .alternateSelectedControlTextColor : .secondaryLabelColor
            isFiltering = isOn
            toolTip = "筛选"
            let name = isOn ? "筛选：\(filter.rawValue)" : "筛选"
            setAccessibilityLabel(name); cell?.setAccessibilityLabel(name)   // 旁白读的是 cell，不设就念图标自带的「过滤」
        }
        private var isFiltering = false { didSet { needsDisplay = true } }
        override func draw(_ rect: NSRect) {
            if isFiltering { NSColor.controlAccentColor.setFill(); NSBezierPath(roundedRect: bounds, xRadius: 5, yRadius: 5).fill() }
            super.draw(rect)
        }

        @objc private func open() { model.filterMenu().popUp(positioning: nil, at: NSPoint(x: 0, y: bounds.maxY + 6), in: self) }
    }
}
extension SidebarModel {
    /// 每次打开时现做，数字是当时的。
    func filterMenu() -> NSMenu {
        let menu = NSMenu(title: "筛选")
        for filter in Filter.allCases {
            let item = FilterItem(title: filter.rawValue, action: #selector(FilterItem.choose), keyEquivalent: "")
            item.target = item; item.run = { [weak self] in self?.filter = filter }
            item.state = filter == self.filter ? .on : .off
            if filter != .all { item.badge = NSMenuItemBadge(count: count(filter)) }
            if filter == .attention {
                item.image = NSImage(systemSymbolName: "exclamationmark.triangle", accessibilityDescription: nil)
                if #available(macOS 27, *) { item.preferredImageVisibility = .visible }   // 不写的话系统默认藏起菜单图标
            }
            menu.addItem(item)
        }
        return menu
    }
}
@MainActor private final class FilterItem: NSMenuItem {
    var run: () -> Void = {}
    @objc func choose() { run() }
}

extension NSColor {
    /// 数值取自画板；不用系统的侧栏材质，它会透出桌面颜色。
    fileprivate static let sidebar = pair(light: (0xF2, 0xF2, 0xF0), dark: (0x29, 0x29, 0x2B))
    fileprivate static let findBox = pair(light: (0xEC, 0xEC, 0xEA), dark: (0x39, 0x39, 0x3C))
    private static func pair(light: (Int, Int, Int), dark: (Int, Int, Int)) -> NSColor {
        NSColor(name: nil) {
            let (red, green, blue) = $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: CGFloat(red) / 255, green: CGFloat(green) / 255, blue: CGFloat(blue) / 255, alpha: 1)
        }
    }
}
