import AppKit
import Contracts
import Look
import os
import StillCapture
import SwiftUI

/// 搜索面板。不激活本应用，因此收起后焦点自然回到原来的应用（HST-03）。
@MainActor final class SearchPanel: NSPanel, NSTextFieldDelegate {
    let model: SearchModel
    let field = NSTextField()
    private let center: any CommandCenter
    private let target: () -> ScreenTarget?, ask: PluginCenterDialogs.Ask
    /// 只在面板打开期间订阅，收起后零活动。
    private var subscription: Subscription?
    var isOpen: Bool { subscription != nil }
    private var quickLook: QuickLookPanel?
    /// 输入框里现在的字。模型改写查询后与它不同，才去动输入框：没必要地碰它会打断输入法。
    private var typed = ""
    /// 失去键盘就收起。
    var closesOnResignKey = true

    /// - Parameter target: 打开前取一次前台窗口。
    /// - Parameter ask: 条目动作失败时弹提示窗。
    init(center: any CommandCenter, sources: [any SearchSource], images: SearchImages = SearchImages(),
         target: @escaping () -> ScreenTarget? = { ScreenTargets.frontWindow() }, ask: @escaping PluginCenterDialogs.Ask = { await Prompt.show($0) }) {
        self.center = center; self.target = target; self.ask = ask
        model = SearchModel(center: center, sources: sources, images: images)
        super.init(contentRect: CGRect(x: 0, y: 0, width: SearchLayout.width, height: SearchLayout.input),
                   styleMask: [.nonactivatingPanel, .titled, .closable, .fullSizeContentView], backing: .buffered, defer: true)
        title = "搜索"
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        // 可关闭才能响应主菜单的 ⌘W；按钮本身不显示。
        for button in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] { standardWindowButton(button)?.isHidden = true }
        // 底色由窗口自己画：圆角、阴影与边缘仍是系统的。
        isOpaque = false; backgroundColor = .plate
        isMovableByWindowBackground = true
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        level = .floating
        collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .transient]
        animationBehavior = .utilityWindow

        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none   // 输入框是面板里唯一的焦点，光标就是标记
        field.font = .systemFont(ofSize: 22)
        field.cell?.isScrollable = true   // 长词横向滚动，默认会折到看不见的第二行
        field.placeholderString = model.placeholder
        field.setAccessibilityLabel("搜索")
        field.delegate = self
        let content = NSHostingView(rootView: SearchView(model: model, field: field) { [weak self] in self?.execute() } run: { [weak self] in self?.run($0) })
        content.sizingOptions = []   // 尺寸由面板按行数定，不靠内容反推
        contentView = content
        model.onChange = { [weak self] in self?.follow() }
    }
    override var canBecomeKey: Bool { true }

    func present() {
        let wake = isOpen ? nil : OSSignposter.stage.beginInterval("wake")
        if !isOpen { begin() }
        layoutIfNeeded()   // 首次打开时 SwiftUI 还没把输入框放进窗口，不先布局就聚焦不了
        makeKeyAndOrderFront(nil)
        makeFirstResponder(field)
        guard let wake else { return }
        // 画面提交后仍握着键盘才算能用；没拿到就不收尾，检查工具按没就绪记。
        RunLoop.main.perform { [weak self] in
            MainActor.assumeIsolated {
                CATransaction.flush()
                if self?.isKeyWindow == true { OSSignposter.stage.endInterval("wake", wake) }
            }
        }
    }
    /// 打开但还没上屏。
    func begin() {
        let target = target()   // 面板自己上来之前取
        subscription = center.changes.observe { [weak self] in self?.model.refresh() }
        field.stringValue = ""; typed = ""
        place()
        model.open(target: target, app: target.flatMap(TargetApp.init))
    }
    func dismiss() {
        guard isOpen else { return }
        subscription = nil
        model.close()
        quickLook?.finish(); quickLook = nil
        orderOut(nil)
    }

    // MARK: 跟着模型变

    private func follow() {
        if model.query != typed { rewrite(model.query) }
        if field.placeholderString != model.placeholder { field.placeholderString = model.placeholder }
        if let file = model.quickLook, isVisible {
            let shown = quickLook ?? QuickLookPanel { [weak self] in self?.model.togglePreview() }
            quickLook = shown
            shown.show(file, over: self)
        } else { quickLook?.finish(); quickLook = nil }
        fit()
    }
    /// 提走标签后光标留在原来那个字前面，其余改写一律到末尾。
    private func rewrite(_ text: String) {
        let old = typed as NSString, tail = field.currentEditor().map { old.length - $0.selectedRange.upperBound } ?? 0
        field.stringValue = text; typed = text
        let length = (text as NSString).length, keeps = old.hasSuffix(text) && (0...length).contains(tail)
        field.currentEditor()?.selectedRange = NSRange(location: keeps ? length - tail : length, length: 0)
    }
    /// 按现有内容改高，顶边不动。换词后第一批结果到之前保持原高，免得边输入边跳。
    private func fit() {
        guard !model.isWaiting else { return }
        let height = SearchLayout.height(of: model)
        if height != frame.height { setFrame(CGRect(x: frame.minX, y: frame.maxY - height, width: SearchLayout.width, height: height), display: true) }
    }
    /// 放在鼠标所在屏幕偏上的位置，长到最高时也不会落到屏幕外。
    private func place() {
        let screens = NSScreen.screens
        guard let area = (Self.index(of: NSEvent.mouseLocation, in: screens.map(\.frame)).map { screens[$0] } ?? .main)?.visibleFrame else { return }
        let top = max(area.minY + SearchLayout.maxHeight, (area.maxY - area.height * 0.2).rounded())
        setFrame(CGRect(x: (area.midX - SearchLayout.width / 2).rounded(), y: top - SearchLayout.input, width: SearchLayout.width, height: SearchLayout.input), display: false)
    }
    /// 指针顶在上沿时纵坐标正好等于 maxY，`contains` 不认。
    static func index(of pointer: CGPoint, in screens: [CGRect]) -> Int? { screens.firstIndex { NSMouseInRect(pointer, $0, false) } }

    // MARK: 执行

    private func execute() { if let action = model.pending { run(action) } else { NSSound.beep() } }
    func run(_ action: SearchResult.Action) {
        switch action.effect {
        case .rewrite(let text, let tokens): model.rewrite(text, tokens)
        // 「预览」就是空格那一下，不论怎么触发都在面板上看，不收起。
        case .run where action.key == Self.space && model.selected?.item.quickLook != nil: model.togglePreview()
        case .run(let body):
            // 收起后才轮到它执行，动作打开的窗口才能拿到焦点。但要在收起之前排上：收起时 `FocusKeeper` 也排了一步交还焦点，
            // 动作得先开始并占住前台，否则焦点先还回去，动作的窗口就落到后面。
            Task { [ask, catalog = center.catalog, weak self] in
                defer { if action.staysOpen { self?.model.settle() } }
                do throws(ActionError) { try await body() } catch {
                    if error == .cancelled { return }
                    if case .failed(.told, _) = error { return }
                    _ = await ask(PluginCenterDialogs.failure(action.failureTitle ?? "没有完成", FailureNotice.text(for: error, in: catalog)))
                }
            }
            if action.staysOpen { model.closeActions() } else { dismiss() }
        }
    }

    // MARK: 按键。输入法组词期间一律先交给输入法。

    private static let space = KeyCombo(49), quickLookKey = KeyCombo(16, .command)   // ⌘Y
    private var isComposing: Bool { (field.currentEditor() as? NSTextView)?.hasMarkedText() == true }

    override func resignKey() { super.resignKey(); if closesOnResignKey { dismiss() } }
    override func performClose(_ sender: Any?) { dismiss() }
    /// 组词时输入法没用掉的 Esc 会一路传到窗口，默认做法是关窗。
    override func cancelOperation(_ sender: Any?) { if !isComposing { dismiss() } }
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.type == .keyDown, !isComposing {
            if event.modifierFlags.intersection([.command, .option, .control, .shift]) == .command, event.charactersIgnoringModifiers?.lowercased() == "k" {
                model.toggleActions()
                return true
            }
            if press(event) { return true }
        }
        return super.performKeyEquivalent(with: event)
    }
    /// 不带修饰键的动作键（空格）也会打进输入框，要在分发之前拦下。
    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, !isComposing, event.modifierFlags.isDisjoint(with: [.command, .option, .control]), press(event) { return }
        super.sendEvent(event)
    }
    private func press(_ event: NSEvent) -> Bool {
        let key = KeyCombo(event.keyCode, KeyCombo.Modifiers(event.modifierFlags))
        if key == Self.quickLookKey || key == Self.space && (model.isActionsOpen || model.quickLook != nil), model.togglePreview() { return true }
        guard let action = model.action(for: key) else { return false }
        run(action)
        return true
    }
    func controlTextDidChange(_ notification: Notification) {
        typed = field.stringValue
        model.type(typed, isComposing: isComposing)
    }
    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        if textView.hasMarkedText() { return false }
        switch selector {
        case #selector(moveUp(_:)): model.move(-1); announce()
        case #selector(moveDown(_:)): model.move(1); announce()
        case #selector(insertNewline(_:)): execute()
        case #selector(cancelOperation(_:)): if !model.back() { dismiss() }
        case #selector(deleteBackward(_:)): return textView.selectedRange() == NSRange(location: 0, length: 0) && model.removeLastToken()
        default: return false
        }
        return true
    }
    /// 焦点一直在输入框里，旁白不会自己读出列表的变化。
    private func announce() {
        guard let row = model.selected else { return }
        let text = model.actionIndex.map { row.item.actions[$0].title } ?? [row.item.title, model.unavailable, row.item.subtitle, row.item.origin].compactMap(\.self).joined(separator: "，")
        AccessibilityNotification.Announcement(text).post()
    }
}

extension TargetApp {
    /// 窗口所属的应用。已经退出、没有名称的为 nil。
    init?(_ target: ScreenTarget) {
        guard case .window(let window) = target, let app = NSRunningApplication(processIdentifier: window.processID), let name = app.localizedName else { return nil }
        self.init(name: name, icon: app.icon)
    }
}
