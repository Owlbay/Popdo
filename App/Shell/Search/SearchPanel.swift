import AppKit
import AppWords
import Contracts
import Look
import os
import StillCapture
import SwiftUI

/// 搜索面板。不激活本应用，因此收起后焦点自然回到原来的应用（HST-03）。
@MainActor final class SearchPanel: NSPanel, NSTextFieldDelegate, @MainActor NSDraggingDestination, @MainActor NSDraggingSource {
    let model: SearchModel
    let field = NSTextField()
    /// 动作层里打字的地方：筛选动作，写新名称。与搜索的分开，打的字才不改搜索词。
    let layerField = NSTextField()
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
    /// 面板正摆在屏幕上。测试里不真的上屏，换掉。
    lazy var isOnScreen: () -> Bool = { [weak self] in self?.isVisible == true }
    /// 把一行拖出去。会真的开始拖动，测试里换掉。
    lazy var lift: (NSDraggingItem, NSEvent) -> Void = { [weak self] item, event in
        guard let self else { return }
        contentView?.beginDraggingSession(with: [item], event: event, source: self)
    }
    /// 等文件夹列出时失去过键盘，列完要拿回来。
    private var isAway = false
    /// 用户换了应用时通知，换到本应用的为真。测试里换掉。
    var watchFront: (@escaping @MainActor (Bool) -> Void) -> Subscription = { body in SearchPanel.watchApps { body($0 == .current) } }
    /// 到了前台的一个应用。`isRegular`：普通应用；授权窗属于系统的后台程序，不是。
    struct FrontApp { let id: pid_t, isOurs: Bool, isRegular: Bool }
    /// 同上，说明是哪一个；等授权时用，先给一次此刻在前台的。测试里换掉。
    var watchSwitches: (@escaping @MainActor (FrontApp) -> Void) -> Subscription = { body in
        let tell = { @MainActor (app: NSRunningApplication?) in if let app { body(FrontApp(id: app.processIdentifier, isOurs: app == .current, isRegular: app.activationPolicy == .regular)) } }
        tell(NSWorkspace.shared.frontmostApplication)
        return SearchPanel.watchApps(tell)
    }
    private static func watchApps(_ body: @escaping @MainActor (NSRunningApplication?) -> Void) -> Subscription {
        let center = NSWorkspace.shared.notificationCenter
        nonisolated(unsafe) let token = center.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            MainActor.assumeIsolated { body(app) }
        }
        return Subscription { center.removeObserver(token) }
    }
    /// 本应用在前台，或键盘在它的窗口里。测试里换掉。
    var isHere: () -> Bool = { NSApp.isActive || NSApp.keyWindow != nil }
    /// 动作打开着别的窗口、还没返回的那几个。面板拿回过键盘就当窗口都关了，不再算。
    private var errands: Set<Int> = [] { didSet { if errands.isEmpty { front = nil } } }
    /// 系统可能正一个个弹授权窗的动作，还没返回的那几个。
    private var consents: Set<Int> = [] { didSet { if consents.isEmpty { switches = nil } } }
    /// 等授权时听谁到了前台；一开始在前台的；授权窗盖上来以前在前台的；授权窗正盖着。
    private var switches: Subscription?, origin: FrontApp?, lastFront: FrontApp?, isPrompted = false
    /// 第几次打开；第几次为动作让开。
    private var visit = 0, lastErrand = 0
    /// 让开以后：键盘真的交出去过；用户换到了别的应用，没换过为空。面板不激活本应用，一开始前台就可能是别人，所以只看之后换没换，不看是谁。
    private var hasLetGo = false, isElsewhere: Bool?, front: Subscription?
    /// 键盘现在给了动作层的哪一页，搜索框里的光标原来在哪。
    private var shownPage: Int?, caret: NSRange?
    /// 刚执行过动作的键。按住不放时后面的重复一律吃掉：⌘⌫ 移走文件后动作层就收了，接着会删掉搜索词。
    private var spent: KeyCombo?
    /// 按下鼠标的那一行，复核过才拖得起来。
    private final class Grip {
        let file: URL, event: NSEvent
        var isReady = false
        init(_ file: URL, _ event: NSEvent) { self.file = file; self.event = event }
    }
    private var grip: Grip?
    /// 正拖着一行出去：是第几次打开时拖起来的。收起又打开以后，那次拖动就与面板无关了。
    private var carried: Int?
    private var isCarrying: Bool { isOpen && carried == visit }
    /// 给拖出去的让开：看不见，也不挡下面的窗口。不撤下窗口，否则会失去键盘，回来时光标和选中就变了。
    private(set) var isAside = false {
        didSet { for window in [self, quickLook].compactMap(\.self) { window.alphaValue = isAside ? 0 : 1; window.ignoresMouseEvents = isAside } }
    }
    /// 结果到齐后停多久才念。
    var pause = Duration.milliseconds(500)
    private var summed = 0, summing: Task<Void, Never>?, saidGroup: SearchCategory?, saidStrip: String?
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
    /// 动作层的也不收拖来的，否则改名时文件会变成一段路径写进新名称。粘贴照系统的来，不当成交入。
    private lazy var layerEditor = {
        let editor = PanelEditor()
        editor.isFieldEditor = true; editor.isRichText = false; editor.importsGraphics = false
        return editor
    }()

    /// - Parameter modes: 有哪几个模式，每次打开读一次。
    /// - Parameter target: 打开前取一次前台窗口。
    /// - Parameter notices: 改动做完时面板已经收起，用它说结果。
    /// - Parameter ask: 条目动作失败时弹提示窗。
    init(center: any CommandCenter, sources: [any SearchSource], modes: SearchModes, images: SearchImages = SearchImages(), mouse: any MouseWatch = SystemMouse(),
         target: @escaping () -> ScreenTarget? = { ScreenTargets.frontWindow() }, notices: (any Notices)? = nil, ask: @escaping PluginCenterDialogs.Ask) {
        self.center = center; self.target = target; self.ask = ask; self.mouse = mouse
        intake = sources.lazy.compactMap { $0 as? IntakeSource }.first?.model
        model = SearchModel(center: center, sources: sources, modes: modes, images: images)
        super.init(contentRect: CGRect(x: 0, y: 0, width: SearchLayout.width, height: SearchLayout.input),
                   styleMask: [.nonactivatingPanel, .titled, .closable, .fullSizeContentView], backing: .buffered, defer: true)
        title = tr("搜索")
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
        field.setAccessibilityLabel(tr("搜索"))
        field.delegate = self
        layerField.isBordered = false; layerField.drawsBackground = false; layerField.focusRingType = .none
        layerField.font = .systemFont(ofSize: 13); layerField.cell?.isScrollable = true
        layerField.delegate = self
        let content = NSHostingView(rootView: SearchView(model: model, field: field, intake: intake, layer: layerField, perform: { [weak self] in self?.perform($0) }, walk: { [weak self] in self?.walk($0) }) { [weak self] in self?.execute() } run: { [weak self] in self?.run($0) })
        content.sizingOptions = []   // 尺寸由面板按行数定，不靠内容反推
        contentView = content
        model.onChange = { [weak self] in self?.follow() }
        model.say = { [weak self] in self?.say($0) }
        model.tell = { done, isFailure in notices.map { Self.tell(done, isFailure, $0, center) } }
        guard let intake else { return }
        registerForDraggedTypes(IntakeDrop.types)
        intake.onChange = { [weak self] in self?.cover() }
        intake.onFinish = { [weak self] in self?.dismiss() }
        intake.onSearch = { [weak self] in self?.model.rewrite("", [$0]) }
        intake.stepAside = { [weak self] isAside in
            guard let self, isOpen else { return }
            if isAside { orderOut(nil) } else { raise() }
        }
    }
    private static func tell(_ done: SearchOutcome, _ isFailure: Bool, _ notices: any Notices, _ center: any CommandCenter) {
        guard let undo = done.undo else { return notices.show(Notice(title: done.text, tone: isFailure ? .warning : .done), onButton: nil) }
        notices.show(Notice(title: done.text, tone: .done, button: tr("撤销"))) {
            Task { do throws(ActionError) { try await undo() } catch { if let reason = SearchModel.reason(for: error, in: center.catalog) { notices.show(Notice(title: reason, tone: .warning), onButton: nil) } } }
        }
    }
    override var canBecomeKey: Bool { true }

    /// 看得见时再按一次热键是收起（用户 2026-12-30 定），有没有键盘都一样：没有键盘时 Esc 送不到。
    /// 看不见的照旧叫出来：给拖出去的让开着，或等文件面板时撤下了。正看着交入的内容时一律收起。
    func present() { if isOpen, intake?.isShowing == true || isOnScreen() && !isAside { dismiss() } else { raise() } }
    /// 从外面交来一个文件夹。面板可能正开着，看着别的内容：一律换过去，Esc 回到原来的搜索。
    func present(in place: SearchToken) { handOver { _ in model.rewrite("", [place]) } }
    /// 从外面交来一个文件：只看它，动作列表直接展开。
    func present(on file: SearchToken) { handOver { model.look(at: file, isNew: $0) } }
    /// 同上，文件来源答不了时：照拖进来的样子看它，不经过搜索。
    func present(taking file: FileRef) { handOver { _ in intake?.take(.file(file)) } }
    /// - Parameter show: 换上交来的。参数：面板是这次才打开的，过后就看不出来了。
    private func handOver(_ show: (Bool) -> Void) {
        let isNew = !isOpen
        if isNew { begin() }
        if let intake, intake.keepsPanel { intake.close(); intake.clear() }   // 正选着图的也不等了
        show(isNew)
        raise()
    }
    private func raise() {
        let wake = isOpen ? nil : OSSignposter.stage.beginInterval("wake")
        if !isOpen { begin() }
        carried = nil; isAside = false   // 拖到一半又叫出来的，就留着
        layoutIfNeeded()   // 首次打开时 SwiftUI 还没把输入框放进窗口，不先布局就聚焦不了
        regain()
        if !model.isActionsOpen { makeFirstResponder(intake?.isShowing == true ? nil : field) }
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
        visit += 1; saidGroup = nil; saidStrip = nil
        subscription = center.changes.observe { [weak self] in self?.model.refresh(); self?.intake?.refresh() }
        field.stringValue = ""; typed = ""
        place()
        model.open(target: target, app: target.flatMap(TargetApp.init))
    }
    func dismiss() {
        guard isOpen else { return }
        subscription = nil
        dismissal = PanelDismissal(); release = nil; isAway = false; errands = []; consents = []; grip = nil; carried = nil; summing?.cancel()
        intake?.close()
        model.close()
        quickLook?.finish(); quickLook = nil
        orderOut(nil)
        isAside = false   // 撤下以后才恢复，免得闪一下
    }

    // MARK: 跟着模型变

    private func follow() {
        if model.query != typed { rewrite(model.query) }
        field.setPlaceholder(model.placeholder)
        turn()
        if let file = model.quickLook, isVisible {
            let shown = quickLook ?? QuickLookPanel { [weak self] in self?.model.togglePreview() }
            quickLook = shown
            shown.show(file, over: self)
        } else { quickLook?.finish(); quickLook = nil }
        fit()
        summarize()
        // 没有键盘，Esc 送不到，点别处也不会再失去一次键盘而收起。正看着交入的内容时本来就留着，不去抢。
        if isAway, !model.isListing, intake?.keepsPanel != true {
            isAway = false
            // 还在编辑的不能重新聚焦：那样会全选，接着打的第一个字就把写好的都换掉。
            if isOpen, !isKeyWindow { takeKeyboard() }
        }
    }
    private func takeKeyboard() {
        regain()
        if field.currentEditor() == nil, !model.isActionsOpen { makeFirstResponder(field) }
    }
    /// 动作层换了一页，键盘跟着走：筛选与改名的字打进层里，搜索词不动；收起后光标回到原处。
    private func turn() {
        guard model.page?.id != shownPage, intake?.isShowing != true else { return }
        if shownPage == nil { caret = field.currentEditor()?.selectedRange }
        shownPage = model.page?.id
        guard let page = model.page else {
            guard field.currentEditor() == nil else { return }
            makeFirstResponder(field)
            let length = (field.stringValue as NSString).length
            field.currentEditor()?.selectedRange = caret.flatMap { $0.upperBound <= length ? $0 : nil } ?? NSRange(location: length, length: 0)
            return
        }
        if case .ask = page.content { makeFirstResponder(nil); return }   // 没有可写的，回车、Esc 由面板自己接
        layerField.stringValue = page.text
        layerField.setAccessibilityLabel(page.isMenu ? tr("筛选动作") : tr("名称"))
        makeFirstResponder(layerField)
        var range = NSRange(location: (page.text as NSString).length, length: 0)
        if case .edit(let edit, _) = page.content, edit.text == page.text { range = NSRange(edit.selection, in: edit.text) }
        layerField.currentEditor()?.selectedRange = range
    }
    /// 结果到齐后念一次各类有几条。停一下再念，接着打字的就不念了。
    private func summarize() {
        guard !model.isLoading, model.round != summed else { return }
        summed = model.round; summing?.cancel()
        summing = Task { [weak self, pause, round = summed] in
            try? await Task.sleep(for: pause)
            guard let self, !Task.isCancelled, model.round == round else { return }
            var parts = [model.summary]
            // 没有能执行的行，回车已经归了一个按钮：先说清是哪一个，免得没听见就按下「开始」。
            if !model.isFocusChosen, let focus = model.focus { parts += [note(focus), name(focus)].compactMap(\.self); saidStrip = focus.strip }
            let text = spoken(parts.filter { !$0.isEmpty })
            if !text.isEmpty { say(text) }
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
            height = model.isWaiting ? max(frame.height, SearchLayout.menuReach(of: model)) : SearchLayout.height(of: model)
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
        if object as? NSTextField === layerField { return layerEditor }
        return intake != nil && object as? NSTextField === field ? editor : super.fieldEditor(createFlag, for: object)
    }

    func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        guard let intake, !intake.isRunning, !intake.isPicking else { return [] }
        let operation = IntakeDrop.operation(sender, on: self)
        if operation != [] { intake.isHovering = true; receive(.entered) }
        return operation
    }
    func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation { intake?.isHovering == true ? IntakeDrop.operation(sender, on: self) : [] }
    func draggingExited(_ sender: (any NSDraggingInfo)?) { intake?.isHovering = false; receive(.exited) }
    func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        guard IntakeDrop.operation(sender, on: self) != [] else { return false }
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

    // MARK: 拖出

    /// 按下就去复核，等真拖起来时多半已经有结果了。
    private func hold(_ event: NSEvent) {
        grip = nil
        let row = intake?.isShowing == true ? nil : row(at: event.locationInWindow)
        isMovableByWindowBackground = row == nil   // 在结果行上按住拖动是拖文件，不是挪窗口
        guard let row, row.unavailable == nil, let file = row.item.dragFile else { return }
        let grip = Grip(file, event)
        self.grip = grip
        guard let verify = row.item.verify else { grip.isReady = true; return }
        Task { [weak self] in
            let reason = await verify()
            guard let self, self.grip === grip else { return }   // 已经松手，或面板收起了
            if let reason { self.grip = nil; model.reject(row.id, reason) } else { grip.isReady = true }
        }
    }
    /// 返回 true 即拖起来了，这个事件不再往下传。
    private func pull(_ event: NSEvent) -> Bool {
        guard let grip, grip.isReady, hypot(event.locationInWindow.x - grip.event.locationInWindow.x, event.locationInWindow.y - grip.event.locationInWindow.y) > 4 else { return false }
        self.grip = nil; carried = visit
        let item = NSDraggingItem(pasteboardWriter: grip.file as NSURL), at = contentView?.convert(event.locationInWindow, from: nil) ?? .zero
        item.setDraggingFrame(CGRect(x: at.x - 16, y: at.y - 16, width: 32, height: 32), contents: model.images.icons[grip.file] ?? NSWorkspace.shared.icon(for: .item))
        lift(item, grip.event)
        return true
    }
    /// 窗口里这一点压着哪一行。动作层盖住的不算。
    private func row(at point: CGPoint) -> SearchModel.Row? {
        if model.isActionsOpen, SearchLayout.layerFrame(of: model).contains(point) { return nil }
        func find(_ view: NSView) -> RowSurface.Surface? {
            if let surface = view as? RowSurface.Surface { return surface.visibleRect.contains(surface.convert(point, from: nil)) ? surface : nil }
            return view.subviews.lazy.compactMap(find).first
        }
        return contentView.flatMap(find).flatMap { surface in model.rows.first { $0.id == surface.row } }
    }
    /// 默认就是复制；不给移动，原件不会因为拖一下就没了。
    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation { .copy }
    /// 拖出面板边缘就让开，要放的地方可能正被它盖着。之后经过原处也不回来，到松手为止。
    func draggingSession(_ session: NSDraggingSession, movedTo screenPoint: NSPoint) {
        if isCarrying, !isAside, !frame.contains(screenPoint) { isAside = true }
    }
    /// 放成了就收起；没放成，面板照原样回来。
    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        guard isCarrying else { return }
        carried = nil
        guard operation == [] else { return dismiss() }
        isAside = false
        if !isKeyWindow { takeKeyboard() }   // 途中经过的应用可能到了前台
    }

    // MARK: 执行

    /// 回车：在动作层里是提交、确认或执行选中的动作，否则是默认动作。
    private func execute() {
        guard !model.isAboutToRun else { return }
        switch model.page?.content {
        case .edit(let edit, let action): return submit(edit, action)
        case .ask(let ask): model.closePage(); return ask.run()
        case .actions, .submenu, .menu, nil: break
        }
        if let source = model.openControl?.source {
            guard let action = model.pending else { return beep() }
            if case .run = action.effect { say(Self.checked(action.title, isOn: !action.isOn)) }
            return run(action, of: source)
        }
        if let focus = model.focus {
            if !model.press(focus, run: { run($0) }) { beep() }   // 勾选项归空格；撤下了的不落到别的上面
            return
        }
        if let category = model.opening { model.open(category); return say(model.zoom?.category.title ?? model.mode.title) }   // 换到了哪一类也要念
        if let action = model.pending { perform(action) } else { beep() }
    }
    /// 在选中的那一行上做：要确认的先在层里确认，再复核，然后才动手。
    func perform(_ action: SearchResult.Action) {
        guard !model.isAboutToRun else { return }
        switch action.effect {
        case .rewrite: return run(action)
        case .run where isPreview(action): return run(action)
        default: break
        }
        let row = model.selection
        let go = { [weak self] () -> Void in self?.model.confirm { self?.run(action, on: row) } }
        if let text = action.confirmation { model.ask(action.title, text, isDestructive: action.isDestructive, run: go) } else { go() }
    }
    /// 新名称：先看能不能用，换了后缀这类的再问一次，最后复核。
    private func submit(_ edit: SearchEdit, _ action: SearchResult.Action) {
        guard let page = model.page, page.problem == nil, !model.isWorking else { return beep() }
        let text = page.text, row = model.selection
        if text == edit.text { return model.closePage() }   // 没改
        let commit = { [weak self] () -> Void in
            self?.model.confirm { [weak self] in
                guard let self else { return }
                // 问着、复核着的时候可能点了「撤销」：名称还留着，等它做完再按一次。
                if !model.change(action, of: row, { () async throws(ActionError) in try await edit.commit(text) }) { beep() }
            }
        }
        model.validate(edit, text) { [weak self] in
            if let question = edit.confirm(text) { self?.model.ask(action.title, question, run: commit) } else { commit() }
        }
    }
    /// 「预览」就是空格那一下，不论怎么触发都在面板上看，不收起。
    private func isPreview(_ action: SearchResult.Action) -> Bool { action.key == Self.space && model.selected?.item.quickLook != nil }
    /// 当场就做，不复核：提示条、空状态上的按钮与「筛选」没有对应的行。
    /// - Parameter source: 「筛选」属于哪个来源，做完要它重查。
    func run(_ action: SearchResult.Action, on row: SearchModel.RowID? = nil, of source: String? = nil) {
        switch action.effect {
        case .rewrite(let text, let tokens): model.rewrite(text, tokens)
        case .run where isPreview(action): model.togglePreview()
        case .run(let body):
            let back = stay(for: action)
            // 收起后才轮到它执行，动作打开的窗口才能拿到焦点。但要在收起之前排上：收起时 `FocusKeeper` 也排了一步交还焦点，
            // 动作得先开始并占住前台，否则焦点先还回去，动作的窗口就落到后面。
            Task { [ask, catalog = center.catalog, weak self] in
                var isFailed = false
                defer { if action.staysOpen { self?.model.settle(isFailed: isFailed, of: source) } }
                do throws(ActionError) { try await body(); _ = back?() } catch {
                    isFailed = true
                    if let back { self?.model.report(error, action.failureTitle ?? tr("没有完成"), isHere: back()); return }   // 面板收起了由通知说，弹窗会抢走键盘
                    guard let reason = SearchModel.reason(for: error, in: catalog) else { return }
                    _ = await ask(PluginCenterDialogs.failure(action.failureTitle ?? tr("没有完成"), reason))
                }
            }
            if action.staysOpen || back != nil { model.closeActions() } else { dismiss() }
        case .change(let body):
            guard !model.isWorking else { return beep() }   // 先看，别白白打开选文件夹的窗口
            let back = stay(for: action)
            model.change(action, of: row, isQuiet: action.opensWindow) { () async throws(ActionError) in
                defer { _ = back?() }
                return try await body()
            }
        case .submenu(let load): model.expand(action, load)
        case .edit(let edit): model.edit(edit, action)
        }
    }
    /// 动作要打开别的窗口：那个窗口还在时面板不收起。系统可能接连弹授权窗的，动作返回以前都不收起。别的动作是 nil。
    /// 调用结果即动作返回了，面板还开着时返回 true。没拿回过键盘的，用户还在这里就拿回来；已经在别的应用里就不抢，收起。
    private func stay(for action: SearchResult.Action) -> (@MainActor () -> Bool)? {
        guard action.opensWindow || action.asksSystem else { return nil }
        lastErrand += 1
        if action.asksSystem {
            if consents.isEmpty { origin = nil; lastFront = nil; isPrompted = false; switches = watchSwitches { [weak self] in self?.arrive($0) } }
            consents.insert(lastErrand)
        }
        if action.opensWindow {
            // 授权窗到了前台不算用户换了应用，那时另由 `arrive` 看。
            if errands.isEmpty { hasLetGo = false; isElsewhere = nil; front = watchFront { [weak self] in if $0 || self?.consents.isEmpty == true { self?.isElsewhere = !$0 } } }
            errands.insert(lastErrand)
        }
        return { [weak self, visit, errand = lastErrand] in
            guard let self, isOpen, self.visit == visit else { return false }
            let wasAsking = consents.remove(errand) != nil, hadWindow = errands.remove(errand) != nil
            guard wasAsking || hadWindow, errands.isEmpty, consents.isEmpty, !isKeyWindow else { return true }
            // 分享菜单不激活本应用，用户点回原来的应用时系统不通知：它一直在前台。只能看键盘还在不在我们这里。
            if hadWindow, isElsewhere ?? !isHere() { dismiss(); return false }
            takeKeyboard()
            return true
        }
    }
    /// 等授权时谁到了前台。换到别的普通应用就是用户走开了；没按鼠标、前台自己还给原来的应用不算：授权窗关掉后系统会还，
    /// 选完文件夹后授权窗拿走键盘时 `FocusKeeper` 也会还。
    private func arrive(_ app: FrontApp) {
        guard let old = lastFront else { origin = app; lastFront = app; return }
        guard app.isOurs || app.isRegular else { isPrompted = true; return }
        let isReturned = !mouse.isDown && (isPrompted && app.id == old.id || old.isOurs && app.id == origin?.id)
        lastFront = app; isPrompted = false
        if app.isOurs { return }
        if !errands.isEmpty { isElsewhere = true } else if !isReturned { dismiss() }   // 选文件夹的窗口还开着，关了再说
    }

    // MARK: 按键。输入法组词期间一律先交给输入法。

    private static let space = KeyCombo(49), quickLookKey = KeyCombo(16, .command), copyKey = KeyCombo(8, .command), undoKey = KeyCombo(6, .command)   // ⌘Y、⌘C、⌘Z
    /// 正在打字的那个输入框的编辑器：搜索的，或动作层里的。
    private var typing: NSTextView? { firstResponder as? NSTextView }
    private var isComposing: Bool { typing?.hasMarkedText() == true }

    override func resignKey() {
        super.resignKey()
        model.number(false)   // 之后松开 ⌘ 就听不到了
        // 没有交入这一层就没有拖入可等；点的是自己的窗口（设置、编辑、贴图）也不等，那里的松手听不到。
        isAway = isOpen && model.isListing; hasLetGo = true
        if closesOnResignKey { receive(.resigned(isMouseDown: intake != nil && mouse.isDown && !mouse.isOverOwnWindow, keeps: isCarrying || intake?.keepsPanel == true || model.isListing || !errands.isEmpty || !consents.isEmpty && !mouse.isDown)) }
    }
    override func becomeKey() {
        super.becomeKey(); isAway = false; receive(.becameKey)
        // 激活本应用时系统可能对还握着键盘的面板再说一遍，那不是窗口关了。
        if !errands.isEmpty, hasLetGo { errands = []; model.showWork() }   // 文件夹选好了，才真的开始复制
    }
    override func performClose(_ sender: Any?) { dismiss() }
    /// 组词时输入法没用掉的 Esc 会一路传到窗口，默认做法是关窗。
    override func cancelOperation(_ sender: Any?) { if let intake, intake.isShowing { intake.clear() } else if !isComposing { escape() } }
    /// 正在改动磁盘的先取消它。其余一次退一步：预览、动作层、浏览的文件夹，最后收起。
    private func escape() { if !model.cancelWork(), model.endsHere || !model.back() && !model.leave() { dismiss() } }
    /// 看着交入的内容、在动作层里确认时没有输入框，回车 Esc 都到这里。
    override func keyDown(with event: NSEvent) {
        guard let intake, intake.isShowing else {
            guard case .ask? = model.page?.content else { return super.keyDown(with: event) }
            switch event.keyCode {
            case 36, 76: if !event.isARepeat { execute() }
            case 53: escape()
            default: super.keyDown(with: event)
            }
            return
        }
        switch event.keyCode {
        case 125: intake.move(1)
        case 126: intake.move(-1)
        case 36, 76: if !event.isARepeat, !intake.execute() { beep() }
        case 53: intake.clear()
        default: super.keyDown(with: event)
        }
    }
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        noticeKey(event)
        if event.type == .keyDown, !isComposing, intake?.isShowing != true {
            if event.modifierFlags.intersection([.command, .option, .control, .shift]) == .command {
                switch event.charactersIgnoringModifiers?.lowercased() {
                case "k": model.toggleActions(); return true
                case "f": if model.toggleMenu() { return true }   // 没有「筛选」时照常往下传
                default: break
                }
            }
            if press(event) || navigate(event) { return true }
        }
        return super.performKeyEquivalent(with: event)
    }
    /// 不带 ⌘ 的键（空格、⌥↑、⌃Tab）系统不一定先问 `performKeyEquivalent`，会打进输入框或移走焦点，要在分发之前拦下。
    override func sendEvent(_ event: NSEvent) {
        noticeKey(event)
        switch event.type {
        case .leftMouseDown: hold(event)
        case .leftMouseDragged: if pull(event) { return }
        case .leftMouseUp: grip = nil; isMovableByWindowBackground = true
        default: break
        }
        if event.type == .flagsChanged { model.number(event.modifierFlags.contains(.command)) }
        if event.type == .keyDown, !isComposing, intake?.isShowing != true, !event.modifierFlags.contains(.command), press(event) || navigate(event) { return }
        super.sendEvent(event)
    }
    /// 按住叫出面板的快捷键不放，接着来的重复不算用户又按了键。
    private func noticeKey(_ event: NSEvent) { if event.type == .keyDown, !event.isARepeat { model.stopExpecting() } }
    private func press(_ event: NSEvent) -> Bool {
        let key = KeyCombo(event.keyCode, KeyCombo.Modifiers(event.modifierFlags))
        if event.isARepeat, key == spent { return true }
        spent = nil
        if let page = model.page, !page.isMenu { return false }   // 改名时都是在打字
        // 选中了字，要复制的是字。动作层刚打开、还没打字时不算：那时选中的是搜索词，不是要复制的。
        if key == Self.copyKey, !model.isActionsOpen || model.isFiltering, (typing?.selectedRange().length ?? 0) > 0 { return false }
        // 有打过的字可撤销时归输入框。按住不放把字撤完了，不接着撤销文件。
        if key == Self.undoKey, !event.isARepeat, model.statusButton == .undo, typing?.undoManager?.canUndo != true { spent = key; model.undo(); return true }
        if key == Self.space, let option = model.option { spent = key; toggle(option); return true }
        let isLook = key == Self.quickLookKey || key == Self.space && !model.isFiltering && (model.isActionsOpen || model.quickLook != nil)
        if isLook, model.openControl == nil, model.togglePreview() { return true }
        guard let action = model.action(for: key) else { return false }
        spent = key
        perform(action)
        return true
    }
    private func toggle(_ option: (source: String, control: SearchControl)) {
        say(Self.checked(option.control.title, isOn: !option.control.isOn))
        model.toggle(option.control, of: option.source)
    }
    private static func checked(_ title: String, isOn: Bool) -> String { spoken([title, isOn ? tr("已勾选") : tr("未勾选")]) }
    /// 数字键 1 至 9 的键码。按位置认，换了键盘布局也是那一排。
    private static let digits: [UInt16: Int] = [18: 1, 19: 2, 20: 3, 21: 4, 23: 5, 22: 6, 26: 7, 28: 8, 25: 9]
    /// 换组、进出文件夹、直达第几条。动作自己占了这些键时轮不到这里；动作层里按了不起作用，也不漏给输入框。
    private func navigate(_ event: NSEvent) -> Bool {
        let modifiers = KeyCombo.Modifiers(event.modifierFlags)
        switch event.keyCode {
        case 48 where modifiers.contains(.control): break   // 没有用处，但不拦下系统会把焦点移走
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
        if notification.object as? NSTextField === layerField { return model.write(layerField.stringValue) }
        typed = field.stringValue
        model.type(typed, isComposing: isComposing)
    }
    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        if textView.hasMarkedText() { return false }
        let isNaming = model.page.map { !$0.isMenu } ?? false
        switch selector {
        case #selector(moveUp(_:)) where isNaming, #selector(moveDown(_:)) where isNaming: return false
        case #selector(moveUp(_:)): model.move(-1); announce()
        case #selector(moveDown(_:)): model.move(1); announce()
        // 「全部文件」之后面板还开着：按住回车不放，不能接着打开刚列出来的第一条。
        case #selector(insertNewline(_:)): if !isRepeating { execute() }
        case #selector(insertTab(_:)): turn(1)
        case #selector(insertBacktab(_:)): turn(-1)
        case #selector(cancelOperation(_:)): escape()
        case #selector(deleteBackward(_:)) where control === field:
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
    /// 焦点一直在输入框里，旁白不会自己读出列表的变化。换了一组先念组名，到了另一条提示先念那句话。
    private func announce() {
        if model.isActionsOpen { if let action = model.actionIndex.map({ model.actions[$0] }) { say(action.isOn ? Self.checked(action.title, isOn: true) : action.title) }; return }
        let focus = model.isFocusChosen ? model.focus : nil, note = focus?.strip == saidStrip ? nil : focus.flatMap(self.note)
        let group = model.group == saidGroup ? nil : model.group?.title
        saidGroup = model.group; saidStrip = focus?.strip
        if let focus { return say(spoken([group, note, name(focus)].compactMap(\.self))) }
        guard let row = model.selected else { return }
        say(spoken([group, row.item.title, model.unavailable, group == nil ? row.kind : nil, row.item.subtitle, row.item.origin].compactMap(\.self)))
    }
    /// 按钮、勾选项所在的那条提示说了什么。
    private func note(_ focus: SearchModel.Stop) -> String? { model.strips.first { $0.id == focus.strip }?.text.map { SearchLayout.split($0).title } }
    private func name(_ focus: SearchModel.Stop) -> String? { model.option.map { Self.checked($0.control.title, isOn: $0.control.isOn) } ?? model.button(at: focus).map { tr("\($0.title)，按钮") } }
    /// 换到下一个、上一个模式，换到了哪个也要念。没有可换的就响一声；动作层里按了不起作用。
    private func turn(_ step: Int) {
        if model.isActionsOpen { return }
        if model.step(step) { say(model.mode.title) } else { beep() }
    }
}

extension TargetApp {
    /// 窗口所属的应用。已经退出、没有名称的为 nil。
    init?(_ target: ScreenTarget) {
        guard case .window(let window) = target, let app = NSRunningApplication(processIdentifier: window.processID), let name = app.localizedName else { return nil }
        self.init(name: name, icon: app.icon)
    }
}

/// 拖来的让给面板。
private class PanelEditor: NSTextView {
    override var acceptableDragTypes: [NSPasteboard.PasteboardType] { [] }
}
/// 搜索框的编辑器。
private final class IntakeEditor: PanelEditor {
    var onPaste: () -> Void = {}, canPaste: () -> Bool = { false }
    override func paste(_ sender: Any?) { onPaste() }
    /// 纯文字的编辑器见剪贴板里只有图片，会把主菜单的「粘贴」判成不可用，⌘V 就到不了上面。
    override func validateUserInterfaceItem(_ item: any NSValidatedUserInterfaceItem) -> Bool { item.action == #selector(paste(_:)) ? canPaste() : super.validateUserInterfaceItem(item) }
    override func validateMenuItem(_ item: NSMenuItem) -> Bool { item.action == #selector(paste(_:)) ? canPaste() : super.validateMenuItem(item) }
}
