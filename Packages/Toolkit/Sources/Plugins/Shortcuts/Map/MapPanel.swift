import AppKit
import Contracts
import KeyDirectory
import Look
import SwiftUI

/// 面板。外壳管显示、摆放与失焦收起，这里只补查找框和按键。
class MapPanel: FloatingPanel, NSTextFieldDelegate {
    let model: MapModel
    let field = NSTextField()

    init(model: MapModel) {
        self.model = model
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none   // 查找框是面板里唯一的焦点，光标就是标记
        field.font = .systemFont(ofSize: 22)
        field.cell?.isScrollable = true
        field.placeholderString = "动作或按键"
        field.setAccessibilityLabel("动作或按键")
        super.init(content: NSHostingView(rootView: MapView(model: model, field: field)),
                   style: Style(takesKeyboard: true, hidesFromCapture: false, closesOnEscape: false, closesOnResign: true, radius: 16))
        title = "全部快捷键"
        collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .transient]
        field.delegate = self
        model.willListen = { [weak self] in self?.prepareToListen() == true }
    }
    func open() {
        placeAsPanel(tallest: MapLayout.tallest)
        show()
        makeFirstResponder(field)
    }

    // MARK: 按键。输入法组词期间一律先交给输入法。

    private var isComposing: Bool { (firstResponder as? NSTextView)?.hasMarkedText() == true }
    /// 先清空，再收起。
    private func escape() {
        if field.stringValue.isEmpty, model.key == nil { return close() }
        field.stringValue = ""
        model.type("")
    }
    override func cancelOperation(_ sender: Any?) { if !isComposing { escape() } }
    /// 外壳没有标题栏，系统的「关闭」对它不起作用。
    override func performClose(_ sender: Any?) { close() }
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if hears(event) { return true }   // 带 ⌘ 的先到这里，不经 sendEvent
        let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
        if modifiers == .command, event.charactersIgnoringModifiers?.lowercased() == "w" { close(); return true }
        // 与登记、提示同一个键码：比字母的话，R 不在这个位置的键盘布局上会对不上。
        if modifiers == .command, KeyCombo(event.keyCode, .command) == MapComponent.retryKey, model.unfinished != nil { model.retry(); return true }
        return super.performKeyEquivalent(with: event)
    }
    func controlTextDidChange(_ notification: Notification) { model.type(field.stringValue) }
    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        if textView.hasMarkedText() { return false }
        switch selector {
        case #selector(moveUp(_:)): model.move(-1); announce()
        case #selector(moveDown(_:)): model.move(1); announce()
        // 框里有字时左右键归光标。
        case #selector(moveLeft(_:)) where field.stringValue.isEmpty: if model.fold(open: false) { announce() }
        case #selector(moveRight(_:)) where field.stringValue.isEmpty: if model.fold(open: true) { announce() }
        case #selector(insertNewline(_:)): model.go()
        // 键块是整块的，⌥⌫、⌘⌫ 也一样清掉。
        case #selector(deleteBackward(_:)) where model.key != nil, #selector(deleteWordBackward(_:)) where model.key != nil, #selector(deleteToBeginningOfLine(_:)) where model.key != nil:
            model.type("")
        case #selector(cancelOperation(_:)): escape()
        default: return false
        }
        return true
    }

    // MARK: 按键查找。只看面板自己收到的按键，不监听别处。

    /// 地球仪键按着没有。
    private var isGlobeDown = false
    /// 刚收下的键，留到它松开或按了别的键。
    private var held: KeyCombo?

    override func sendEvent(_ event: NSEvent) {
        if !hears(event) { super.sendEvent(event) }
        // 组词时没有 controlTextDidChange，不等字上屏就清键块。只动模型，查找框里没打完的字不受影响。
        if model.key != nil, isComposing { model.type("") }
    }
    /// 失去键盘就等不到按键，也等不到松手。
    override func resignKey() { stopHearing(); super.resignKey() }

    /// 不是键盘窗口时不开始：收不到按键，也等不到「失去键盘」来结束，全局键会一直撤着。
    private func prepareToListen() -> Bool {
        guard isKeyWindow else { return false }
        held = nil   // 上一个还按着就又点了按钮：它的松手不能结束这一次
        if isComposing, let editor = firstResponder as? NSTextView { editor.inputContext?.discardMarkedText(); editor.unmarkText() }
        AccessibilityNotification.Announcement("按下组合键，Esc 取消").post()
        return true
    }
    private func stopHearing() { held = nil; model.stopListening() }
    /// 返回真即由按键查找用掉了，不再往下传。
    private func hears(_ event: NSEvent) -> Bool {
        switch event.type {
        case .flagsChanged:
            // 只认地球仪键自己的变化：按着方向键、功能键时事件上也有这一位。
            let isDown = event.modifierFlags.contains(.function)
            if event.keyCode == 63 || !isDown { isGlobeDown = isDown }
            // 按着 ⌘ 时系统不送主键的松开，所以修饰键松开也算松手。主键可能还按着，`held` 留着挡它的重复。
            if let held, !Self.modifiers(event).isSuperset(of: held.modifiers) { model.stopListening() }
            return false
        case .keyUp:
            guard let held, held.keyCode == event.keyCode else { return false }
            stopHearing()
            return true
        case .keyDown:
            if held != nil {
                if event.isARepeat { return true }   // 一直按着 ⌫ 或 Esc，不能接着清键块、收面板
                stopHearing()
            }
            guard model.isListening else { return false }
            let combo = KeyCombo(event.keyCode, Self.modifiers(event))
            // 128 以上是地球仪键单按、调度中心这类专用键，不是组合键的主键，继续等。
            if event.isARepeat || combo.keyCode > 127 { return true }
            held = combo
            if combo == KeyCombo(53) { model.stopListening(); return true }
            field.stringValue = ""
            model.hear(Keystroke(combo, globe: isGlobeDown && !Self.madeWithGlobe.contains(combo.keyCode)))
            announce(after: model.key?.spokenText)
            return true
        default: return false
        }
    }
    /// 笔记本键盘上要按着地球仪键才打得出来的：⌤ ⌦ ↖ ↘ ⇞ ⇟ 与 F1–F12。那时地球仪键已经用掉了，不算组合的一部分。
    private static let madeWithGlobe: Set<UInt16> = [76, 117, 115, 119, 116, 121, 122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111]
    private static func modifiers(_ event: NSEvent) -> KeyCombo.Modifiers {
        let pairs: [(NSEvent.ModifierFlags, KeyCombo.Modifiers)] = [(.command, .command), (.option, .option), (.control, .control), (.shift, .shift)]
        return pairs.reduce(into: []) { if event.modifierFlags.contains($1.0) { $0.insert($1.1) } }
    }

    /// 焦点一直在查找框里，旁白不会自己读出列表的变化。
    /// - Parameter key: 刚收到的键，先念它。
    private func announce(after key: String? = nil) {
        guard let item = model.selected else {
            if let key { AccessibilityNotification.Announcement([key, model.message?.title ?? ""].joined(separator: "，")).post() }
            return
        }
        let text = switch item.body {
        case .title(let name, _, let isOpen, _): "\(name)，\(isOpen ? "已展开" : "已收起")"
        case .row(let row, _): ([row.spoken] + [row.detail, model.destination?.title ?? ""].filter { !$0.isEmpty }).joined(separator: "，")
        case .tail: ""
        }
        AccessibilityNotification.Announcement([key, text].compactMap(\.self).joined(separator: "，")).post()
    }
}
