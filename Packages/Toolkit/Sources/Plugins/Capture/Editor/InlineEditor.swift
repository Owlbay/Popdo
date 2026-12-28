import AppKit
import Contracts
import Look
import Words

/// 直接编辑用的浮窗，画布与工具条各一扇。用贴图时原应用一直在前台，所以拿到键盘也不把本应用带到前台。
final class InlinePanel: NSPanel {
    weak var editor: InlineEditor?
    /// 工具条平时不收按键：点它的按钮时，正在输入的文字不能断。按 Tab 走进去，或在水印的文字框里打字时才收。
    var takesKeys: Bool

    init(_ content: NSView, frame: CGRect, takesKeys: Bool) {
        self.takesKeys = takesKeys
        super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        contentView = content
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        canHide = false
        isRestorable = false
        isOpaque = false; backgroundColor = .clear; hasShadow = false   // 默认是有的
        animationBehavior = .none
        acceptsMouseMovedEvents = true
        allowsToolTipsWhenApplicationIsInactive = true
    }
    override var canBecomeKey: Bool { takesKeys && editor?.isAway != true }
    override var canBecomeMain: Bool { false }
    /// 系统默认会把窗口推离菜单栏，那样就盖不准贴图了。
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }

    @objc func undo(_ sender: Any?) { editor?.undo() }
    @objc func redo(_ sender: Any?) { editor?.redo() }
    @objc func copy(_ sender: Any?) { editor?.copyImage() }
    override func performClose(_ sender: Any?) { editor?.done() }
    /// 本应用不在前台时主菜单收不到按键，这几个组合键自己认。
    override func performKeyEquivalent(with event: NSEvent) -> Bool { editor?.handleCommand(event) == true || super.performKeyEquivalent(with: event) }
    override func sendEvent(_ event: NSEvent) {
        guard let editor else { return super.sendEvent(event) }
        if editor.isFinishing, [.keyDown, .leftMouseDown, .leftMouseDragged, .rightMouseDown].contains(event.type) { return }
        if event.type == .keyDown, editor.handleFocus(event, in: self) { return }
        guard event.type == .leftMouseDown else { return super.sendEvent(event) }
        // 先拿回键盘再处理：工具条里正打的字就此结束，这一下也照样落到图上。
        if self === editor.panel { if !isKeyWindow { editor.giveKeys(to: self) }; return super.sendEvent(event) }
        // 滑杆、分段和文字框不像按钮，窗口没拿着键盘时不理会点击；借给它用这一下。
        let isBorrowing = !takesKeys && (contentView?.hitTest(event.locationInWindow) as? NSControl)?.acceptsFirstMouse(for: event) == false, wasWriting = editor.writing != nil
        if isBorrowing { editor.giveKeys(to: self) }
        super.sendEvent(event)
        if isBorrowing || wasWriting, editor.writing == nil { editor.giveKeys(to: editor.panel) }   // 点的是文字框就留着
    }
}

/// 盖在一张贴图正上方的画布，旁边一条工具条。没有标题栏、灰底和阴影：阴影由下面的贴图出。
/// 画布是贴图的子窗口，工具条是画布的子窗口：贴图藏起、升降层级，系统带着它们一起走。
@MainActor final class InlineEditor: NSObject {
    /// 圆角与贴图相同。
    static let radius: CGFloat = 8

    let canvas: Canvas, view: CanvasView, scroll: CanvasScrollView, panel: InlinePanel, bar: InlinePanel, tools: InlineBar
    /// 贴图窗口。只当普通窗口用，不认得它的类型。
    private(set) weak var host: NSWindow?
    /// 贴图的范围与所在屏幕的可见区域，AppKit 全局坐标。
    let frame: CGRect, area: CGRect
    private let services: EditorController.Services
    /// 那块屏幕还在、贴图也还在原处。
    var isInPlace: () -> Bool = { true }
    /// 按了「完成」，正在合成；成了之后画布也不再收操作，等着收起。
    private(set) var isFinishing = false
    /// 合成好了，只等贴图换图。
    private var isDone = false
    private let requests: AsyncStream<Void>, request: AsyncStream<Void>.Continuation
    private var copying: Task<Bool, Never>?, fading: Task<Void, Never>?
    private var isSaving = false
    private(set) var savedURL: URL?
    private let thumbnail = Thumbnail(), ring = FocusRing()
    private var focusChanges: NSKeyValueObservation?, hiding: NSKeyValueObservation?
    /// 跟着贴图藏起来了，两扇窗都不接键盘：贴图回来时，系统会把跟着露出的子窗口设成键盘窗口，而用户可能正在别处打字。
    fileprivate var isAway = false
    private(set) var isClosed = false

    init(_ canvas: Canvas, on host: NSWindow, area: CGRect, services: EditorController.Services) {
        let frame = host.frame
        self.canvas = canvas; self.host = host; self.frame = frame; self.area = area; self.services = services
        view = CanvasView(canvas)
        view.tools = InlineBar.offered
        scroll = CanvasScrollView(view, fixed: Self.magnification(of: canvas.backdrop.base.pointSize, filling: frame.size) / canvas.backdrop.base.scale)
        let root = NSView(frame: CGRect(origin: .zero, size: frame.size))
        root.wantsLayer = true
        root.layer?.cornerRadius = Self.radius; root.layer?.masksToBounds = true   // 只裁显示，交还的仍是整张
        scroll.frame = root.bounds; scroll.autoresizingMask = [.width, .height]
        root.addSubview(scroll)
        panel = InlinePanel(root, frame: frame, takesKeys: true)
        tools = InlineBar(canvas)
        bar = InlinePanel(tools, frame: .zero, takesKeys: false)
        (requests, request) = AsyncStream.makeStream(bufferingPolicy: .bufferingNewest(1))
        super.init()
        panel.editor = self; bar.editor = self; tools.editor = self
        panel.title = canvas.title; bar.title = canvas.title
        bar.hasShadow = true   // 工具条的阴影交给系统：自己画要在窗口里留白，留白会挡住后面的点击
        panel.initialFirstResponder = view
        view.onEscape = { [weak self] in self?.done() }
        // 按钮停用、撤走时系统自己换焦点，不经过 makeFirstResponder，所以盯着属性。
        focusChanges = bar.observe(\.firstResponder) { [weak self] _, _ in MainActor.assumeIsolated { self?.focusMoved() } }
        // 藏起当场就要记下：通知晚一拍，贴图可能已经回来了。
        hiding = panel.observe(\.isVisible) { [weak self] _, _ in MainActor.assumeIsolated { if let self, !self.panel.isVisible { self.isAway = true } } }
        canvas.takeFocus = { [weak self] in if let self { giveKeys(to: panel) } }   // 文字框在另一扇窗里
        for (name, object, action) in [(NSApplication.didChangeScreenParametersNotification, nil, #selector(checkPlace)),
                                       (NSWindow.didMoveNotification, host, #selector(checkPlace)), (NSWindow.didResizeNotification, host, #selector(checkPlace)),
                                       (NSWindow.didChangeOcclusionStateNotification, host, #selector(follow)), (NSWindow.willCloseNotification, host, #selector(hostWillClose)),
                                       (NSWindow.didResignKeyNotification, bar, #selector(barLostKeys))] as [(Notification.Name, NSWindow?, Selector)] {
            NotificationCenter.default.addObserver(self, selector: action, name: name, object: object)
        }
        placeBar()
    }
    /// 贴图缩放到了几倍。窗口只有整点尺寸，向上取过整；取回来的数差不到一个点。
    static func magnification(of image: CGSize, filling frame: CGSize) -> CGFloat {
        func whole(_ length: CGFloat) -> CGFloat { (length - 0.001).rounded(.up) }
        return CGSize(width: whole(image.width), height: whole(image.height)) == frame ? 1 : min(frame.width / image.width, frame.height / image.height)
    }

    func show() {
        panel.contentView?.layoutSubtreeIfNeeded()
        panel.makeFirstResponder(view)
        bringForward()
    }
    /// 盖到贴图上并拿到键盘。贴图正藏着就等它回来。测试换掉它，不真的显示窗口。
    lazy var bringForward: () -> Void = { [weak self] in
        self?.follow()
        if let panel = self?.panel, panel.isVisible { panel.makeKey() }
    }
    /// 贴图藏起或回来了。系统平时会带着子窗口走，这里补上没带到的；只管显示，不拿键盘。
    @objc func follow() {
        guard let host, !isClosed else { return }
        guard host.isVisible else {
            isAway = true
            for window in [bar, panel] where window.isVisible { window.orderOut(nil) }
            return
        }
        attach(panel, to: host)
        if !isDone, panel.isVisible { attach(bar, to: panel) }
        isAway = false   // 已经露出来了，之后点它才拿键盘
    }
    /// 父窗口看得见时，挂上就会显示。
    private func attach(_ window: NSWindow, to parent: NSWindow) {
        guard window.parent !== parent || !window.isVisible else { return }
        window.parent?.removeChildWindow(window)
        parent.addChildWindow(window, ordered: .above)
    }
    /// 先摘下再藏：还挂着的窗口关掉，贴图会留着它的引用。
    private func detach(_ window: NSWindow) {
        window.parent?.removeChildWindow(window)
        window.orderOut(nil)
    }
    /// 露出的几块变了就重新摆放。
    func placeBar() {
        guard !isClosed else { return }
        bar.setFrame(tools.arrange(beside: frame, in: area), display: true)
        bar.invalidateShadow()
    }
    /// 屏幕断开，或贴图被挪走、改了大小，画布就盖不准了。
    @objc private func checkPlace() { if !isInPlace() { done() } }
    /// 贴图没等结果就关了：不留孤窗，画好的照样合成交还。
    @objc private func hostWillClose() {
        if isDone { return close() }
        detach(bar); detach(panel)
        host = nil
        done()
    }

    // MARK: 键盘
    // 正按着鼠标拖动时不动文档，否则松手会把刚撤销的对象又放回来。
    func undo() { if !view.isDragging, !view.undoTyping(redo: false) { canvas.undo() } }
    func redo() { if !view.isDragging, !view.undoTyping(redo: true) { canvas.redo() } }
    /// 返回是否已处理。
    func handleCommand(_ event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection([.command, .shift, .option, .control]), key = event.charactersIgnoringModifiers?.lowercased()
        guard modifiers == .command || modifiers == [.command, .shift] && key == "z" else { return false }
        if isFinishing { return true }
        let typing = view.typingView
        switch key {
        // 框里没有可撤的就只是结束输入，不去动别的标注；同在图上打字。
        case "z" where modifiers == .command && writing?.hasMarkedText() == false && canvas.document.watermark == unwritten: giveKeys(to: panel)
        case "z": modifiers == .command ? undo() : redo()
        case let key? where writing != nil && "xcva".contains(key): return (writing?.delegate as? WatermarkText.Field)?.performKeyEquivalent(with: event) == true
        case "c": if let typing { typing.copy(nil) } else { copyImage() }
        case "w": if let host { host.performClose(nil) } else { done() }   // 关贴图；它会反过来让画布先完成
        case "x" where typing != nil: typing?.cut(nil)
        case "v" where typing != nil: typing?.paste(nil)
        case "a" where typing != nil: typing?.selectAll(nil)
        default: return false
        }
        return true
    }
    /// 键盘停着的按钮、分段或滑块。
    private var focused: NSControl? { bar.firstResponder as? NSControl }
    /// 正在工具条里打的字。打字时按键都归它。
    var writing: NSTextView? { bar.firstResponder as? NSTextView }
    /// 开始打字之前，图上的水印。
    private var unwritten: Watermark?
    private var isWriting = false
    private func focusMoved() {
        ring.move(to: focused)
        guard isWriting != (writing != nil) else { return }
        isWriting.toggle()
        if isWriting { unwritten = canvas.document.watermark; giveKeys(to: bar) }   // 没有文字时，文字框一出现就自己要键盘
    }
    /// 有焦点的按钮停用、文字框撤走了：键盘交还画布，否则按键没人接。
    func takeBackKeys() { if bar.takesKeys, bar.firstResponder === bar { giveKeys(to: panel) } }
    /// 离开按钮后回到哪里。
    private var home: NSView { view.typingView ?? view }
    /// 与编辑窗口同一套：Tab 在画布与各按钮之间轮转，空格、回车执行，Esc 回画布。返回是否已处理。
    func handleFocus(_ event: NSEvent, in window: InlinePanel) -> Bool {
        if window === bar, writing != nil { return false }
        if window === bar, focused == nil {   // 有焦点的按钮停用或撤走了，按键没人接
            move(to: home)
            panel.sendEvent(event)
            return true
        }
        guard event.modifierFlags.isDisjoint(with: [.command, .option, .control]), !view.isDragging, focused != nil || panel.firstResponder === view else { return false }
        switch event.keyCode {
        case 48:
            let stops = [home] + tools.stops, at = stops.firstIndex { $0 === focused } ?? 0
            move(to: stops[(at + (event.modifierFlags.contains(.shift) ? -1 : 1) + stops.count) % stops.count])
        case 49, 36, 76:
            guard let focused, !(focused is NSSlider) else { return false }
            if !event.isARepeat { focused.pressByKey() }
        case 53 where focused != nil: move(to: home)
        default: return false
        }
        return true
    }
    private func move(to stop: NSView) {
        guard stop.window === bar else { return giveKeys(to: panel) }
        giveKeys(to: bar)
        bar.makeFirstResponder(stop)
    }
    func giveKeys(to window: InlinePanel) {
        bar.takesKeys = window === bar
        if window === panel { bar.makeFirstResponder(nil); panel.makeFirstResponder(home) }
        if window.isVisible { isAway = false; window.makeKey() }
    }
    /// 用户点了画布或别的窗口。
    @objc private func barLostKeys() { bar.takesKeys = false; bar.makeFirstResponder(nil) }

    // MARK: 完成
    func done() {
        guard !isFinishing, !isClosed else { return }
        isFinishing = true
        request.yield()
    }
    /// 等到用户点「完成」。没有标注就抛 `.cancelled`；没合成出来则画布留着，说明原因，接着等。
    func result() async throws(ActionError) -> ImageRef {
        // 组件会记住这里最后的工具。水印不能留给下一张：一选中它就会画上，而那要由用户每次决定。
        defer { if canvas.tool == .watermark, !isClosed { canvas.select(.pen) } }
        for await _ in requests {
            if let image = try await finish() { return image }
            isFinishing = false
            if host == nil { throw .stale }   // 贴图已经不在，没有地方说明原因
        }
        throw .cancelled
    }
    private func finish() async throws(ActionError) -> ImageRef? {
        canvas.commitDraft()   // 正画着就断开屏幕、按 ⌘W：这一笔也算
        canvas.settle()
        // 刚按过的复制要做完；没办成就留下，让用户看到原因。
        if let copying, await !copying.value { return nil }
        if isSaving { show(EditorController.panelOpen); return nil }
        guard !canvas.document.marks.isEmpty || canvas.document.watermark != nil else { throw .cancelled }
        do throws(ActionError) {
            let image = try await services.compose(canvas.document, on: canvas)
            canvas.select(nil as Mark.ID?)   // 把手和选中框不在图里，换图那一下也不能有
            isDone = true
            detach(bar)
            return image
        } catch {
            if error == .cancelled || !services.owner.isActive { throw error }
            show(.init(text: tr("\(tr("没有完成"))：\(EditorController.text(for: error))"), isFailure: true))
            return nil
        }
    }

    // MARK: 复制与保存
    /// 复制现在看到的整张图，画布留着。
    func copyImage() {
        guard !view.isDragging, !isClosed else { return }
        canvas.settle()
        let document = canvas.document, previous = copying
        previous?.cancel()   // 内容可能变了，只写最后一次
        copying = Task {
            _ = await previous?.value
            var error: ActionError?
            do throws(ActionError) {
                guard let clipboard = services.clipboard else { throw .missing(Capability.clipboard.id) }
                let image = try await services.compose(document, on: canvas)
                defer { image.release() }
                try await clipboard.write(.image(image))
            } catch let failure { error = failure }
            if Task.isCancelled { return false }
            copying = nil
            show(.init(text: error.map { tr("\(tr("没有复制"))：\(EditorController.text(for: $0))") } ?? tr("已复制"), isFailure: error != nil))
            return error == nil
        }
    }
    private func show(_ notice: Canvas.Notice) {
        fading?.cancel()
        fading = canvas.show(notice, in: panel)
    }
    /// 没有未完成的标注就是 nil。
    var unsaved: UnsavedItem? {
        guard canvas.isDirty else { return nil }
        return UnsavedItem(id: canvas.source.current, title: canvas.title, save: { [self] () async throws(ActionError) in try await saveImage() },
                           detail: tr("编辑中"), thumbnail: thumbnail.image(of: canvas), savedLocation: { [self] in canvas.isDirty ? nil : savedURL },
                           reveal: { [weak self] in if let self, !isClosed { bringForward() } })
    }
    /// 停用、退出时统一保存走这里。只标记已保存，不收起。询问窗开着时贴图已让到后面，画布跟着，挡不住保存面板。
    private func saveImage() async throws(ActionError) {
        guard let files = services.files else { throw .missing(Capability.imageFiles.id) }
        guard !isSaving else { throw .failed(.file, tr("「\(canvas.title)」的保存面板还开着")) }
        isSaving = true
        defer {
            isSaving = false
            if canvas.notice == EditorController.panelOpen { canvas.notice = nil }
        }
        canvas.finishInput()
        let document = canvas.document, image = try await services.compose(document, on: canvas)
        defer { image.release() }
        savedURL = try await files.save(image, suggestedName: canvas.fileName).url
        canvas.markSaved(document)
    }

    // MARK: 收起
    /// 收窗，释放底图与撤销记录，并取消还在途中的工作。立即返回；工作真正停下要另等 `finishWork()`。
    func close() {
        guard !isClosed else { return }
        isClosed = true
        request.finish()
        copying?.cancel()
        fading?.cancel()
        focusChanges = nil; hiding = nil
        for window in [bar, panel] { detach(window); window.close(); window.contentView = nil }
        canvas.close()
    }
    func finishWork() async {
        _ = await copying?.value
        await canvas.finishWork()
    }
}
