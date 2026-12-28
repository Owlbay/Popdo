import AppKit
import AppWords
import Contracts
import Look
import SwiftUI

/// 通用页的「菜单栏常用项」（画板 BaseGeneral、BaseGeneralAdd）。
struct FavoritesSection: View {
    static let title = tr("菜单栏常用项"), remove = tr(key: .init("favorites.remove", defaultValue: "取消固定", comment: "动作：把命令移出菜单栏的常用项"))
    let store: FavoritesStore
    @State private var selection: AnyHashable?
    @State private var drag: RowDrag<ActionID>?

    var body: some View {
        VStack(spacing: cardGroupSpacing) {
            if store.isOverLimit { WarningBar(tr("最多 \(FavoritesStore.limit) 个，先移走一个")) {} }
            KeyboardRows(name: Self.title, ids: store.shown.map { AnyHashable($0.id) }, selection: $selection, act: act) { cursor in
                CardGroup(Self.title) {
                    if rows.isEmpty { Text(tr("没有常用项")).font(.system(size: 13)).foregroundStyle(.quiet).frame(maxWidth: .infinity, minHeight: reorderRowHeight) } else {
                        VStack(spacing: 0) {
                            ForEach(Array(rows.enumerated()), id: \.element.id) { index, action in
                                if index > 0 { Divider().padding(.horizontal, 14) }
                                row(action, cursor)
                            }
                        }
                    }
                } accessory: {
                    Text("\(rows.count) / \(FavoritesStore.limit)").font(.system(size: 12)).monospacedDigit().foregroundStyle(.quiet)
                    if !store.isFull, !store.candidates.isEmpty { AddButton(sections: [store.candidates.map(add)]).fixedSize().background(.control, in: .rect(cornerRadius: 6)) }
                }
            }
        }
        .onChange(of: store.shown.map(\.id)) { drag = nil }   // 拖着的时候功能被关掉了，原来的次序作废
    }
    private var rows: [ActionDescriptor] { RowDrag.arranged(store.shown, by: \.id, while: drag) }

    private func row(_ action: ActionDescriptor, _ cursor: RowCursor) -> some View {
        HStack(spacing: 10) {
            DragHandle(id: action.id, ids: store.shown.map(\.id), drag: $drag, move: store.move)
            Image(systemName: action.symbol).font(.system(size: 13)).frame(width: 17).accessibilityHidden(true)
            Text(action.title).font(.system(size: 13)).lineLimit(1)
            Spacer(minLength: 0)
            if let combo = store.shortcut(action.id) {
                Text(combo.displayText).font(.system(size: 12)).tracking(1).foregroundStyle(.quiet).accessibilityLabel(combo.spokenText)
            }
            Button { store.unpin(action.id) } label: { Image(systemName: "minus").font(.system(size: 12)).frame(width: 28, height: 28).contentShape(.rect) }
                .buttonStyle(.plain).help(Self.remove).accessibilityLabel(tr("取消固定「\(action.title)」"))
        }
        .padding(.horizontal, 14).frame(height: reorderRowHeight)
        .row(action.id, cursor)
        .reorderable(action.id, drag: drag, title: action.title) { move(action.id, $0) }
    }

    // MARK: 改

    private func add(_ action: ActionDescriptor) -> KeyCommand { KeyCommand(title: action.title, symbol: action.symbol) { store.pin(action.id) } }
    private func move(_ id: ActionID, _ offset: Int) { RowDrag.nudge(id, by: offset, in: store.shown.map(\.id), move: store.move) }
    /// ⌥↑ ⌥↓ 移动，⌫ 取消固定。
    private func act(_ press: KeyPress, _ row: AnyHashable) -> Bool {
        guard let id = row.base as? ActionID, let index = store.shown.firstIndex(where: { $0.id == id }) else { return false }
        switch press.key {
        case .upArrow: move(id, -1)
        case .downArrow: move(id, 1)
        case "\u{7F}", .delete, .deleteForward:   // ⌫ 实际送来的是 U+007F
            store.unpin(id)
            // 停到补上来的那一行，不用从头走。
            selection = store.shown.isEmpty ? nil : AnyHashable(store.shown[min(index, store.shown.count - 1)].id)
        default: return false
        }
        return true
    }
}

/// 组名右侧的加号，点了弹菜单。用 AppKit 的：系统没开「键盘导航」时 Tab 也要到得了。
private struct AddButton: NSViewRepresentable {
    let sections: [[KeyCommand]]
    func makeNSView(context: Context) -> Button { Button() }
    func updateNSView(_ button: Button, context: Context) { button.sections = sections }
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: Button, context: Context) -> CGSize? { CGSize(width: 26, height: 22) }

    final class Button: NSButton {
        var sections: [[KeyCommand]] = []
        private let ring = FocusRing()
        init() {
            super.init(frame: .zero)
            isBordered = false; imagePosition = .imageOnly
            image = NSImage(systemSymbolName: "plus", accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 12, weight: .regular))
            contentTintColor = .labelColor
            toolTip = tr("添加常用项")
            setAccessibilityLabel(tr("添加常用项")); cell?.setAccessibilityLabel(tr("添加常用项"))   // 旁白读的是 cell
            target = self; action = #selector(open)
        }
        @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
        override var acceptsFirstResponder: Bool { true }
        override var canBecomeKeyView: Bool { window != nil && !isHiddenOrHasHiddenAncestor }
        override func becomeFirstResponder() -> Bool { ring.move(to: self); return super.becomeFirstResponder() }
        override func resignFirstResponder() -> Bool { ring.move(to: nil); return super.resignFirstResponder() }
        @objc private func open() { NSMenu(sections, title: tr("添加常用项")).popUp(positioning: nil, at: NSPoint(x: 0, y: bounds.maxY + 4), in: self) }
    }
}
