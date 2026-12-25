import AppKit
import Contracts
import Look
import os
import StillCapture
import SwiftUI

/// 搜索面板。不激活本应用，因此收起后焦点自然回到原来的应用（HST-03）。
@MainActor final class SearchPanel: NSPanel, NSTextFieldDelegate, @MainActor NSDraggingDestination {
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
    /// 旁白念一句。
    var say: (String) -> Void = { AccessibilityNotification.Announcement($0).post() }
    /// 提示音。
    var beep: () -> Void = { NSSound.beep() }
    /// 拿回键盘。会把面板放上屏幕，测试里换掉。
    lazy var regain: () -> Void = { [weak self] in self?.makeKeyAndOrderFront(nil) }
    /// 等文件夹列出时失去过键盘，列完要拿回来。
    private var isAway = false
    /// 拖入、粘贴来的内容；没有登记这个来源就没有，面板只管搜索。
    private let intake: IntakeModel?, mouse: any MouseWatch
    private var dismissal = PanelDismissal(), release: Subscription?
    /// 输入框换成自己的编辑器：⌘V 先看是不是交来一样东西；拖来的让给面板，否则文件会变成一段路径文字。
    private lazy var editor = {
        let editor = IntakeEditor()
        editor.isFieldEditor = true; editor.isRichText = false; editor.importsGraphics = false
        editor.onPaste = { [weak self] in self?.paste(nil) }
        editor.canPaste = { [weak self] in if let intake = self?.intake { IntakeDrop.canPaste(from: intake.board) } else { false } }
        return editor
    }()

    /// - Parameter target: 打开前取一次前台窗口。
    /// - Parameter ask: 条目动作失败时弹提示窗。
    init(center: any CommandCenter, sources: [any SearchSource], images: SearchImages = SearchImages(), mouse: any MouseWatch = SystemMouse(),
         target: @escaping () -> ScreenTarget? = { ScreenTargets.frontWindow() }, ask: @escaping PluginCenterDialogs.Ask) {
        self.center = center; self.target = target; self.ask = ask; self.mouse = mouse
        intake = sources.lazy.compactMap { $0 as? IntakeSource }.first?.model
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
        field.setPlaceholder(model.placeholder)
        field.setAccessibilityLabel("搜索")
        field.delegate = self
        let content = NSHostingView(rootView: SearchView(model: model, field: field, intake: intake) { [weak self] in self?.execute() } run: { [weak self] in self?.run($0) })
        content.sizingOptions = []   // 尺寸由面板按行数定，不靠内容反推
        contentView = content
        model.onChange = { [weak self] in self?.follow() }
        guard let intake else { return }
        registerForDraggedTypes(IntakeDrop.types)
        intake.onChange = { [weak self] in self?.cover() }
        intake.onFinish = { [weak self] in self?.dismiss() }
        intake.stepAside = { [weak self] isAside in
            guard let self, isOpen else { return }
            if isAside { orderOut(nil) } else { raise() }
        }
    }
    override var canBecomeKey: Bool { true }

    /// 正看着交入的内容时再按一次热键是收起：那时面板可能没有键盘，Esc 送不到。
    func present() { if isOpen, intake?.isShowing == true { dismiss() } else { raise() } }
    private func raise() {
        let wake = isOpen ? nil : OSSignposter.stage.beginInterval("wake")
        if !isOpen { begin() }
        layoutIfNeeded()   // 首次打开时 SwiftUI 还没把输入框放进窗口，不先布局就聚焦不了
        makeKeyAndOrderFront(nil)
        makeFirstResponder(intake?.isShowing == true ? nil : field)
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
        subscription = center.changes.observe { [weak self] in self?.model.refresh(); self?.intake?.refresh() }
        field.stringValue = ""; typed = ""
        place()
        model.open(target: target, app: target.flatMap(TargetApp.init))
    }
    func dismiss() {
        guard isOpen else { return }
        subscription = nil
        dismissal = PanelDismissal(); release = nil; isAway = false
        intake?.close()
        model.close()
        quickLook?.finish(); quickLook = nil
        orderOut(nil)
    }

    // MARK: 跟着模型变

    private func follow() {
        if model.query != typed { rewrite(model.query) }
        field.setPlaceholder(model.placeholder)
        if let file = model.quickLook, isVisible {
            let shown = quickLook ?? QuickLookPanel { [weak self] in self?.model.togglePreview() }
            quickLook = shown
            shown.show(file, over: self)
        } else { quickLook?.finish(); quickLook = nil }
        fit()
        // 没有键盘，Esc 送不到，点别处也不会再失去一次键盘而收起。正看着交入的内容时本来就留着，不去抢。
        if isAway, !model.isListing, intake?.keepsPanel != true {
            isAway = false
            // 还在编辑的不能重新聚焦：那样会全选，接着打的第一个字就把写好的都换掉。
            if isOpen, !isKeyWindow { regain(); if field.currentEditor() == nil { makeFirstResponder(field) } }
        }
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
        let height: CGFloat
        // 拖到面板上时不变矮，否则指针会落到面板外面，来回闪。
        if let intake, intake.isHovering { height = max(frame.height, IntakeLayout.hovering) } else if let intake, intake.isShowing { height = IntakeLayout.height(of: intake) } else {
            // 类别条当场就画，至少给它留出地方。
            height = model.isWaiting ? max(frame.height, SearchLayout.header(of: model)) : SearchLayout.height(of: model)
        }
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

    // MARK: 交入（拖入、⌘V、选图）

    /// 换上或撤下交入的内容。那时没有输入框，按键由面板自己接。
    private func cover() {
        guard let intake, isOpen else { return }
        if intake.isShowing {
            while model.back() {}
            if firstResponder !== self { makeFirstResponder(nil) }
        } else if field.currentEditor() == nil {
            makeFirstResponder(field)
            field.currentEditor()?.selectedRange = NSRange(location: (field.stringValue as NSString).length, length: 0)
        }
        fit()
    }
    private func take(_ parcel: IntakeParcel) {
        guard let intake else { return }
        guard case .text(let text) = parcel else { return intake.take(parcel) }
        // 文字只当查询词，不当命令名，也不当路径（CTL-08）。
        while model.back() {}
        intake.clear(); intake.handed = text
        if model.query == text { model.refresh() } else { model.type(text) }
    }
    /// ⌘V。输入框在编辑时由它的编辑器转过来，看着交入的内容时系统直接送到这里。
    @objc func paste(_ sender: Any?) {
        guard let intake else { return }
        let board = intake.board
        if let parcel = IntakeDrop.paste(from: board) { return take(parcel) }
        guard intake.isShowing else {
            intake.handed = board.string(forType: .string)
            editor.readSelection(from: board, type: .string)
            return
        }
        // 与输入框里同一条规则：图片附带文字的，要的是文字。
        if let text = board.string(forType: .string), !text.allSatisfy(\.isWhitespace) { take(.text(text)) }
    }
    override func fieldEditor(_ createFlag: Bool, for object: Any?) -> NSText? {
        intake != nil && object as? NSTextField === field ? editor : super.fieldEditor(createFlag, for: object)
    }

    func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        guard let intake, !intake.isRunning, !intake.isPicking else { return [] }
        let operation = IntakeDrop.operation(sender.draggingSourceOperationMask)
        if operation != [] { intake.isHovering = true; receive(.entered) }
        return operation
    }
    func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation { intake?.isHovering == true ? IntakeDrop.operation(sender.draggingSourceOperationMask) : [] }
    func draggingExited(_ sender: (any NSDraggingInfo)?) { intake?.isHovering = false; receive(.exited) }
    func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        let parcel = IntakeDrop.accept(pasteboard: sender.draggingPasteboard)
        intake?.isHovering = false
        guard let parcel else { return false }
        receive(.dropped)
        take(parcel)
        if isVisible { makeKey() }   // 键盘回到面板，回车就是第一项
        return true
    }
    func draggingEnded(_ sender: any NSDraggingInfo) { intake?.isHovering = false; receive(.ended) }

    private func receive(_ event: PanelDismissal.Event) {
        guard isOpen else { return }
        if dismissal.receive(event) { return dismiss() }
        guard dismissal.isWaiting else { release = nil; return }
        guard release == nil else { return }
        release = mouse.onRelease { [weak self] in self?.receive(.released) }
        if !mouse.isDown { receive(.released) }   // 装上之前就松开了
    }

    // MARK: 执行

    private func execute() {
        if let category = model.opening { return change { model.choose(category) } }
        if let action = model.pending { run(action) } else { beep() }
    }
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
        case .change, .submenu, .edit: beep()   // 还没有来源给这三种
        }
    }

    // MARK: 按键。输入法组词期间一律先交给输入法。

    private static let space = KeyCombo(49), quickLookKey = KeyCombo(16, .command)   // ⌘Y
    private var isComposing: Bool { (field.currentEditor() as? NSTextView)?.hasMarkedText() == true }

    override func resignKey() {
        super.resignKey()
        model.number(false)   // 之后松开 ⌘ 就听不到了
        // 没有交入这一层就没有拖入可等；点的是自己的窗口（设置、编辑、贴图）也不等，那里的松手听不到。
        isAway = isOpen && model.isListing
        if closesOnResignKey { receive(.resigned(isMouseDown: intake != nil && mouse.isDown && !mouse.isOverOwnWindow, keeps: intake?.keepsPanel == true || model.isListing)) }
    }
    override func becomeKey() { super.becomeKey(); isAway = false; receive(.becameKey) }
    override func performClose(_ sender: Any?) { dismiss() }
    /// 组词时输入法没用掉的 Esc 会一路传到窗口，默认做法是关窗。
    override func cancelOperation(_ sender: Any?) { if let intake, intake.isShowing { intake.clear() } else if !isComposing { escape() } }
    /// 一次退一步：预览、动作层、浏览的文件夹，最后收起。
    private func escape() { if !model.back(), !model.leave() { dismiss() } }
    /// 看着交入的内容时没有输入框，↑ ↓ 回车 Esc 都到这里。
    override func keyDown(with event: NSEvent) {
        guard let intake, intake.isShowing else { return super.keyDown(with: event) }
        switch event.keyCode {
        case 125: intake.move(1)
        case 126: intake.move(-1)
        case 36, 76: if !event.isARepeat, !intake.execute() { beep() }
        case 53: intake.clear()
        default: super.keyDown(with: event)
        }
    }
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.type == .keyDown, !isComposing, intake?.isShowing != true {
            if event.modifierFlags.intersection([.command, .option, .control, .shift]) == .command, event.charactersIgnoringModifiers?.lowercased() == "k" {
                model.toggleActions()
                return true
            }
            if press(event) || navigate(event) { return true }
        }
        return super.performKeyEquivalent(with: event)
    }
    /// 不带 ⌘ 的键（空格、⌥↑、⌃Tab）系统不一定先问 `performKeyEquivalent`，会打进输入框或移走焦点，要在分发之前拦下。
    override func sendEvent(_ event: NSEvent) {
        if event.type == .flagsChanged { model.number(event.modifierFlags.contains(.command)) }
        if event.type == .keyDown, !isComposing, intake?.isShowing != true, !event.modifierFlags.contains(.command), press(event) || navigate(event) { return }
        super.sendEvent(event)
    }
    private func press(_ event: NSEvent) -> Bool {
        let key = KeyCombo(event.keyCode, KeyCombo.Modifiers(event.modifierFlags))
        if key == Self.quickLookKey || key == Self.space && (model.isActionsOpen || model.quickLook != nil), model.togglePreview() { return true }
        guard let action = model.action(for: key) else { return false }
        run(action)
        return true
    }
    /// 数字键 1 至 9 的键码。按位置认，换了键盘布局也是那一排。
    private static let digits: [UInt16: Int] = [18: 1, 19: 2, 20: 3, 21: 4, 23: 5, 22: 6, 26: 7, 28: 8, 25: 9]
    /// 换类别、换组、进出文件夹、直达第几条。动作自己占了这些键时轮不到这里；动作层里按了不起作用，也不漏给输入框。
    private func navigate(_ event: NSEvent) -> Bool {
        let modifiers = KeyCombo.Modifiers(event.modifierFlags)
        switch event.keyCode {
        case 48 where modifiers == .control: if !model.isActionsOpen { change { model.chooseNext() } }
        case 125 where modifiers == .option: model.jump(1); announce()
        case 126 where modifiers == .option: model.jump(-1); announce()
        case 125 where modifiers == .command: walk(model.enter)
        case 126 where modifiers == .command: walk(model.leaveFolder)
        case let code where modifiers == .command:
            guard let number = Self.digits[code] else { return false }
            if !event.isARepeat, model.pick(number) { execute() }
        default: return false
        }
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
        // 「全部文件」之后面板还开着：按住回车不放，不能接着打开刚列出来的第一条。
        case #selector(insertNewline(_:)): if !isRepeating { execute() }
        case #selector(insertTab(_:)): walk(model.enter)
        case #selector(insertBacktab(_:)): walk(model.leaveFolder)
        case #selector(cancelOperation(_:)): escape()
        case #selector(deleteBackward(_:)):
            guard textView.selectedRange() == NSRange(location: 0, length: 0) else { return false }
            if model.removeLastToken() { return true }
            guard textView.string.isEmpty, model.place != nil else { return false }
            if !isRepeating { model.leaveFolder() }   // 按住退格删字，删空了不能接着一层层退出去
        default: return false
        }
        return true
    }
    private var isRepeating: Bool { NSApp.currentEvent.map { $0.type == .keyDown && $0.isARepeat } ?? false }
    /// 进出文件夹。走不动就响一声；动作层里按了不起作用。
    private func walk(_ step: () -> Bool) {
        if model.isActionsOpen { return }
        if step() { if let place = model.place { say(place.title) } } else { beep() }
    }
    /// 焦点一直在输入框里，旁白不会自己读出列表的变化。
    private func announce() {
        guard let row = model.selected else { return }
        let text = model.actionIndex.map { row.item.actions[$0].title } ?? [row.item.title, model.unavailable, row.item.subtitle, row.item.origin].compactMap(\.self).joined(separator: "，")
        say(text)
    }
    /// 换类别，换到了哪一类也要念。
    private func change(_ choose: () -> Void) {
        let old = model.category
        choose()
        if model.category != old { say(model.category?.title ?? "全部") }
    }
}

extension TargetApp {
    /// 窗口所属的应用。已经退出、没有名称的为 nil。
    init?(_ target: ScreenTarget) {
        guard case .window(let window) = target, let app = NSRunningApplication(processIdentifier: window.processID), let name = app.localizedName else { return nil }
        self.init(name: name, icon: app.icon)
    }
}

/// 搜索框的编辑器。
private final class IntakeEditor: NSTextView {
    var onPaste: () -> Void = {}, canPaste: () -> Bool = { false }
    override func paste(_ sender: Any?) { onPaste() }
    /// 纯文字的编辑器见剪贴板里只有图片，会把主菜单的「粘贴」判成不可用，⌘V 就到不了上面。
    override func validateUserInterfaceItem(_ item: any NSValidatedUserInterfaceItem) -> Bool { item.action == #selector(paste(_:)) ? canPaste() : super.validateUserInterfaceItem(item) }
    override func validateMenuItem(_ item: NSMenuItem) -> Bool { item.action == #selector(paste(_:)) ? canPaste() : super.validateMenuItem(item) }
    override var acceptableDragTypes: [NSPasteboard.PasteboardType] { [] }
}
