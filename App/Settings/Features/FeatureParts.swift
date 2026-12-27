import AppKit
import AppWords
import Contracts
import Look
import SwiftUI

/// 组件自己出的毛病：一句红字加一个按钮。
struct ComponentFault {
    let text: String, button: String, spoken: String
    let run: () -> Void
}
extension PluginCenterModel {
    /// 两样都有时先说没停干净：放干净之前重置不了。
    func fault(of row: ComponentRow) -> ComponentFault? {
        if case .releaseFailed(let reason) = row.state {
            return ComponentFault(text: reason, button: tr("重试"), spoken: tr("重新停止「\(row.title)」")) { [self] in Task { await retryRelease(row.id) } }
        }
        guard row.issues.contains(where: { if case .preferences = $0 { true } else { false } }) else { return nil }
        return ComponentFault(text: tr("设置读不出来"), button: tr("重置…"), spoken: tr("重置「\(row.title)」的设置…")) { [self] in Task { await resetPreferences(row.id) } }
    }
}

/// 名称后面的红字。放不下时截断，全文在悬停提示里。
struct FaultText: View {
    let text: String, lines: Int
    init(_ text: String, lines: Int = 1) { self.text = text; self.lines = lines }
    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: "exclamationmark.triangle").font(.system(size: 12)).accessibilityHidden(true)
            Text(text).font(.system(size: 12, weight: .medium)).lineLimit(lines)
        }.foregroundStyle(.failure).help(text)
    }
}
struct FaultButton: View {
    let fault: ComponentFault, isDisabled: Bool
    var body: some View { Button(fault.button, action: fault.run).controlSize(.large).disabled(isDisabled).accessibilityLabel(fault.spoken) }
}
/// 正在停止：文字加转圈。
struct StoppingLabel: View {
    var body: some View {
        Text(tr("正在停止")).font(.system(size: 12)).foregroundStyle(.quiet)
        ProgressView().controlSize(.small).accessibilityHidden(true)
    }
}

/// 一页里能用方向键走的行。不依赖系统的「键盘导航」设置：整组是一个焦点，上下键换行，别的键交给页面。
struct KeyboardRows<Content: View>: View {
    let name: String, ids: [AnyHashable]
    @Binding var selection: AnyHashable?
    /// 返回 false 即这一行不认这个键。
    let act: (KeyPress, AnyHashable) -> Bool
    @ViewBuilder let content: (RowCursor) -> Content
    @FocusState private var isFocused: Bool

    var body: some View {
        content(RowCursor(current: isFocused ? selection : nil) { selection = $0; isFocused = true })
            .contentShape(.rect)
            .focusable().focusEffectDisabled().focused($isFocused)
            .accessibilityElement(children: .contain).accessibilityLabel(name)
            .onKeyPress(phases: [.down, .repeat]) { press in
                switch press.key {
                // ⌥↑ ⌥↓ 留给能排序的行。
                case .upArrow where !press.modifiers.contains(.option): move(-1)
                case .downArrow where !press.modifiers.contains(.option): move(1)
                default:
                    guard press.phase == .down, let id = selection, ids.contains(id), act(press, id) else { return .ignored }
                }
                return .handled
            }
    }
    /// 到头就停住；还没选中时从第一行开始。
    private func move(_ step: Int) {
        guard let first = ids.first else { return }
        selection = ids.firstIndex { $0 == selection }.map { ids[min(max($0 + step, 0), ids.count - 1)] } ?? first
    }
}
struct RowCursor {
    /// 键盘停着的行；焦点不在这一组时为 nil，不留一条选中底。
    let current: AnyHashable?
    let choose: (AnyHashable) -> Void
}
extension View {
    /// 键盘能停的一行：点一下也停在它上面。
    func row(_ id: some Hashable, _ cursor: RowCursor) -> some View {
        background { if cursor.current == AnyHashable(id) { SelectedRowFill(isFocused: true).padding(2) } }
            .contentShape(.rect)
            .onTapGesture { cursor.choose(AnyHashable(id)) }
    }
}

/// 页头右侧的总开关。用 AppKit 的：系统没开「键盘导航」时 Tab 也要到得了，空格切换。
struct HeaderSwitch: NSViewRepresentable {
    let name: String, isOn: Bool, isEnabled: Bool
    /// 换一边。现在是开是关由它自己查：`isOn` 要等页面刷新才更新，照它算，刷新前送到的第二下会白按。
    let toggle: () -> Void
    func makeNSView(context: Context) -> Switch { Switch() }
    func updateNSView(_ view: Switch, context: Context) {
        view.flip = toggle; view.isOn = isOn
        view.isEnabled = isEnabled
        view.setAccessibilityLabel(name)
    }
    final class Switch: NSSwitch {
        var flip: () -> Void = {}
        /// 真实状态。点了之后可能还要询问，没做成的话不能停在点过的样子。
        var isOn = false { didSet { show() } }
        private func show() { state = isOn ? .on : .off }
        init() {
            super.init(frame: .zero); target = self; action = #selector(toggle)
            setAccessibilityRole(.checkBox); setAccessibilitySubrole(.switch)   // 默认报成按钮，与组件行的开关读法不同
        }
        @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
        /// 停用时 AppKit 会把焦点收回窗口，之后也不还。正拿着焦点就要回来：关得慢时，停完还能接着按。
        override var isEnabled: Bool {
            get { super.isEnabled }
            set {
                let hadFocus = window?.firstResponder === self
                super.isEnabled = newValue
                if hadFocus, window?.firstResponder !== self { keepsFocus = true; window?.makeFirstResponder(self); keepsFocus = false }
            }
        }
        private var keepsFocus = false
        override var acceptsFirstResponder: Bool { isEnabled || keepsFocus }
        override var canBecomeKeyView: Bool { isEnabled && window != nil && !isHiddenOrHasHiddenAncestor }
        @objc private func toggle() { flip(); show() }
    }
}

/// 页头的「更多」。
struct MoreButton: NSViewRepresentable {
    let sections: [[KeyCommand]]
    func makeNSView(context: Context) -> Button { Button() }
    func updateNSView(_ button: Button, context: Context) { button.sections = sections }
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: Button, context: Context) -> CGSize? { CGSize(width: 28, height: 28) }

    final class Button: NSButton {
        var sections: [[KeyCommand]] = []
        init() {
            super.init(frame: .zero)
            isBordered = false; imagePosition = .imageOnly; focusRingType = .exterior
            image = NSImage(systemSymbolName: "ellipsis", accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 14, weight: .regular))
            contentTintColor = .labelColor
            toolTip = tr("更多")
            setAccessibilityLabel(tr("更多")); cell?.setAccessibilityLabel(tr("更多"))   // 旁白读的是 cell
            target = self; action = #selector(open)
        }
        @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
        /// 不依赖系统的「键盘导航」设置，Tab 就能到，空格打开。
        override var acceptsFirstResponder: Bool { true }
        override var canBecomeKeyView: Bool { window != nil && !isHiddenOrHasHiddenAncestor }
        @objc private func open() { NSMenu(sections, title: tr("更多")).popUp(positioning: nil, at: NSPoint(x: 0, y: bounds.maxY + 4), in: self) }
    }
}
extension NSMenu {
    /// 与右键菜单同一份命令，从按钮或键盘打开时用。
    @MainActor convenience init(_ sections: [[KeyCommand]], title: String) {
        self.init(title: title)
        autoenablesItems = false
        for (index, section) in sections.enumerated() {
            if index > 0 { addItem(.separator()) }
            for command in section { addItem(CommandItem(command)) }
        }
    }
}
@MainActor private final class CommandItem: NSMenuItem {
    private let run: () -> Void
    init(_ command: KeyCommand) {
        run = command.run
        super.init(title: command.title, action: #selector(choose), keyEquivalent: "")
        target = self
        isEnabled = command.isEnabled
        image = NSImage(systemSymbolName: command.symbol, accessibilityDescription: nil)
        if #available(macOS 27, *) { preferredImageVisibility = .visible }   // 不写的话系统默认藏起菜单图标
    }
    @available(*, unavailable) required init(coder: NSCoder) { fatalError() }
    @objc private func choose() { run() }
}
/// 键盘打开右键菜单时，菜单贴着哪一行。
struct MenuAnchor: NSViewRepresentable {
    @MainActor final class Place { weak var view: NSView? }
    let place: Place
    func makeNSView(context: Context) -> NSView { let view = NSView(); place.view = view; return view }
    func updateNSView(_ view: NSView, context: Context) { place.view = view }
}
