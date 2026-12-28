import AppKit
import Contracts
import KeyDirectory
import Look
import SwiftUI
import Words

/// 面板。外壳管显示与失焦收起，这里补摆在哪、收字的输入框、按键与滚动。
class MapPanel: FloatingPanel, NSTextFieldDelegate {
    let model: MapModel
    /// 一直在、一直有焦点，没有字时看不见。移出再放回会丢焦点、断组词。
    let field = NSTextField()

    init(model: MapModel) {
        self.model = model
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none   // 面板里唯一的焦点，光标就是标记
        field.font = .systemFont(ofSize: MapView.fieldFont)
        field.cell?.isScrollable = true
        field.setAccessibilityLabel(tr("动作或按键"))
        super.init(content: NSHostingView(rootView: MapView(model: model, field: field)),
                   style: Style(takesKeyboard: !model.isHeld, hidesFromCapture: false, closesOnEscape: false, closesOnResign: !model.isHeld, radius: 16))
        title = tr("全部快捷键")
        collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .transient]
        field.delegate = self
        model.willListen = { [weak self] in self?.prepareToListen() == true }
        model.onReady = { [weak self] in self?.present() }
        NotificationCenter.default.addObserver(self, selector: #selector(screensChanged), name: NSApplication.didChangeScreenParametersNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(textMoved), name: NSTextView.didChangeSelectionNotification, object: nil)
    }
    /// 开始读。读齐了，或等了一会儿还没齐，面板才出现。
    func open() {
        measure()
        model.open(in: Self.table(in: room))
    }

    // MARK: 摆在哪：指针所在的屏幕，居中

    /// 那块屏幕的可见区。
    private var room = CGRect.zero
    private var display: CGDirectDisplayID?

    /// 还在的话是原来那块屏幕，不然是指针所在的。测试里换掉。
    func findRoom() -> CGRect {
        func number(_ screen: NSScreen) -> CGDirectDisplayID? { screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID }
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { display != nil && number($0) == display } ?? NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? .main
        display = screen.flatMap(number)
        return screen?.visibleFrame ?? room
    }
    private func measure() { room = findRoom() }
    /// 表最大能放多大：可见区四边留空，再减去内边距与底栏。
    static func table(in room: CGRect) -> CGSize {
        CGSize(width: min(room.width - SheetLayout.margin * 2, SheetLayout.widest) - SheetLayout.padding * 2,
               height: room.height - SheetLayout.margin * 2 - SheetLayout.padding * 2 - SheetLayout.footer)
    }
    private func settle() {
        place { [weak self] size in
            let room = self?.room ?? .zero
            return CGRect(x: (room.midX - size.width / 2).rounded(), y: (room.midY - size.height / 2).rounded(), width: size.width, height: size.height)
        }
    }
    private func present() {
        settle()
        show()
        if !model.isHeld { makeFirstResponder(field) }   // 按住显示的没有输入框，键盘一直归原来的应用
    }
    @objc private func screensChanged() {
        guard model.stage != .waiting, model.snapshot != nil else { return }
        measure()
        model.resize(to: Self.table(in: room))
        settle()
    }

    // MARK: 按键。输入法组词期间一律先交给输入法。

    private var isComposing: Bool { (firstResponder as? NSTextView)?.hasMarkedText() == true }
    /// 输入框里看得见的字告诉模型，没上屏的也算：组词时 `field.stringValue` 还是旧的，也没有 controlTextDidChange。
    private func tellDraft() { model.compose((firstResponder as? NSTextView)?.string ?? field.stringValue) }
    @objc private func textMoved(_ notification: Notification) { if let editor = notification.object as? NSTextView, editor === firstResponder { tellDraft() } }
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
        if model.isHeld { return false }
        if hears(event) { return true }   // 带 ⌘ 的先到这里，不经 sendEvent
        let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
        if modifiers == .command, event.charactersIgnoringModifiers?.lowercased() == "w" { close(); return true }
        // 与登记、提示同一个键码：比字母的话，R 不在这个位置的键盘布局上会对不上。
        if modifiers == .command, KeyCombo(event.keyCode, .command) == MapComponent.retryKey, model.canRetry { model.retry(); return true }
        return super.performKeyEquivalent(with: event)
    }
    func controlTextDidChange(_ notification: Notification) { model.type(field.stringValue) }
    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        if textView.hasMarkedText() { return false }
        switch selector {
        case #selector(moveUp(_:)): model.move(-1); announce()
        case #selector(moveDown(_:)): model.move(1); announce()
        // 框里有字时左右键归光标。
        case #selector(moveLeft(_:)) where field.stringValue.isEmpty: model.moveAcross(-1); announce()
        case #selector(moveRight(_:)) where field.stringValue.isEmpty: model.moveAcross(1); announce()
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
        if event.type == .scrollWheel {
            return roll(x: event.scrollingDeltaX, y: event.scrollingDeltaY, isPrecise: event.hasPreciseScrollingDeltas, phase: event.phase, momentum: event.momentumPhase, at: event.timestamp)
        }
        if !hears(event) { super.sendEvent(event) }
        // 组词时没有 controlTextDidChange，不等字上屏就清键块。只动模型，查找框里没打完的字不受影响。
        if model.key != nil, isComposing { model.type(""); tellDraft() }
    }
    /// 失去键盘就等不到按键，也等不到松手。
    override func resignKey() { stopHearing(); super.resignKey() }

    /// 不是键盘窗口时不开始：收不到按键，也等不到「失去键盘」来结束，全局键会一直撤着。
    private func prepareToListen() -> Bool {
        guard isKeyWindow else { return false }
        held = nil   // 上一个还按着就又点了按钮：它的松手不能结束这一次
        if isComposing, let editor = firstResponder as? NSTextView { editor.inputContext?.discardMarkedText(); editor.unmarkText() }
        AccessibilityNotification.Announcement(tr("按下组合键，Esc 取消")).post()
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
            if let key = model.key { AccessibilityNotification.Announcement(MapList.spoken([key.spokenText, model.result])).post() }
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

    /// 焦点一直在输入框里，旁白不会自己读出选中的变化。
    private func announce() {
        guard let row = model.selected else { return }
        AccessibilityNotification.Announcement(MapList.spoken([row.spoken, model.destination?.title ?? ""].filter { !$0.isEmpty })).post()
    }

    // MARK: 滚动。滚轮与触控板，上下左右都算左右滚。

    /// 触控板最近一下走了多少、在什么时候，松手时照它估还会滑多远。
    private var speed: CGFloat = 0, moved: TimeInterval = 0
    /// 没有手势信息的精细滚动攒着，够了走一栏。
    private var saved: CGFloat = 0

    func roll(x: CGFloat, y: CGFloat, isPrecise: Bool, phase: NSEvent.Phase, momentum: NSEvent.Phase, at time: TimeInterval) {
        guard model.stage == .sheet, momentum.isEmpty else { return }   // 惯性在松手时已经算进去了
        let distance = -(abs(x) > abs(y) ? x : y)
        if !phase.isEmpty {
            if phase.contains(.began) { speed = 0 }
            if distance != 0 { model.pull(by: distance); speed = distance; moved = time }
            // 停住了再松手，就停在手边。
            if !phase.isDisjoint(with: [.ended, .cancelled]) { model.settle(carrying: time - moved > 0.1 ? 0 : speed * 10) }
        } else if isPrecise {
            saved += distance
            if abs(saved) >= 40 { model.scroll(by: saved > 0 ? 1 : -1); saved = 0 }
        } else if distance != 0 { model.scroll(by: distance > 0 ? 1 : -1) }
    }
}
