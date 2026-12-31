import AppKit
import CaptureCommon
import Contracts
import ImageIO
import Look
import SwiftUI
import UniformTypeIdentifiers
import Words

/// 撤销、重做、复制走响应链：主菜单的 ⌘Z、⇧⌘Z、⌘C 不论焦点在画布、输入框还是工具栏，最终都到这里。
final class EditorWindow: NSWindow {
    weak var controller: EditorController?
    @objc func undo(_ sender: Any?) { controller?.undo() }
    @objc func redo(_ sender: Any?) { controller?.redo() }
    @objc func copy(_ sender: Any?) { controller?.copyAndClose() }
    override func cancelOperation(_ sender: Any?) { controller?.escape(isRepeat: NSApp.currentEvent?.type == .keyDown && NSApp.currentEvent?.isARepeat == true) }
    override func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(undo): controller?.canUndo == true
        case #selector(redo): controller?.canRedo == true
        case #selector(copy(_:)): controller?.canvas.isCropping == false
        default: super.validateMenuItem(item)
        }
    }
    /// 主菜单里没有的几个组合键。
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if super.performKeyEquivalent(with: event) { return true }
        guard let controller, attachedSheet == nil else { return false }
        let modifiers = event.modifierFlags.intersection([.command, .option, .control])
        if modifiers == [.command, .option], event.charactersIgnoringModifiers == "c" { controller.copyImage(); return true }
        guard modifiers == .command else { return false }
        switch event.charactersIgnoringModifiers {
        case "s": controller.save()
        case "o": controller.pickImage()
        case "\r", "\u{3}": controller.copyAndClose()
        case "=", "+": controller.zoomIn()
        case "-": controller.zoomOut()
        case "0": controller.zoom(to: 1)
        case "9": controller.fit()
        default: return false
        }
        return true
    }
    /// 画布的跟踪区不管上面有没有浮条，都会换成画图的指针。系统先通知跟踪区、再把移动交给窗口，所以在这里换回来。
    override func sendEvent(_ event: NSEvent) {
        // 在分发之前接：没开「键盘导航」时，按钮和 SwiftUI 的样式条会把这几个键吞掉（已实测）。
        if event.type == .keyDown, controller?.handleFocus(event) == true { return }
        super.sendEvent(event)
        if event.type == .mouseMoved, let controller, let hit = contentView?.hitTest(event.locationInWindow), !hit.isDescendant(of: controller.scroll) { NSCursor.arrow.set() }
    }
}

/// 一扇编辑窗口：界面、导出、交接与关闭。
@MainActor final class EditorController: NSObject, NSWindowDelegate, EditorCommands {
    struct Services {
        let owner: Owner, clipboard: (any Clipboard)?, files: (any ImageFiles)?, handoff: (any ActionHandoff)?
    }
    let canvas: Canvas, view: CanvasView, scroll: CanvasScrollView, window: EditorWindow
    private let services: Services
    /// 窗口已收起、底图已释放。
    var onClose: () -> Void = {}
    /// 给这张图另开一扇窗。图像交出去就归对方管。
    var openAnother: (ImageRef, _ name: String?) async throws(ActionError) -> Void = { image, _ in image.release() }
    /// 选一个图片文件，nil 即取消。贴在窗口上打开；测试据此直接给出位置。
    lazy var chooseFile: () async -> URL? = { [weak self] in await self?.showOpenPanel() }
    private var copying: (task: Task<Bool, Never>, document: Document)?
    /// 复制成功就关窗的那一次，还没轮到处理。
    private var leavingCopy: (task: Task<Bool, Never>, document: Document)?
    /// 正在交接。`accepted` 在对方受理（或没有成功）时结束；整个任务则要等对方做完，可能很久。
    private var delivering: (task: Task<Void, Never>, accepted: AsyncStream<Never>)?
    /// 上一次交接没有成功，不含用户自己取消的。
    private var isRefused = false
    private var saving: Task<Void, Never>?, closing: Task<Void, Never>?
    private var isSaving = false
    private var preparingPhoto: Task<Void, Never>?
    private var photoService: NSSharingService?
    /// 正在选图片、读剪贴板或开新窗。
    private var opening: Task<Bool, Never>?
    /// 失败提示上的下一步，只对那一条提示有效。
    private var remedy: (notice: Canvas.Notice, value: Remedy)?
    private var fading: Task<Void, Never>?
    /// 上一次存到了哪里。
    private(set) var savedURL: URL?
    private let thumbnail = Thumbnail()
    private lazy var topBar = TopBar(canvas: canvas, commands: self)
    private lazy var stage = Stage(scroll, canvas: canvas, commands: self)
    private lazy var overview = OverviewColumn(scroll, canvas: canvas)
    private let ring = FocusRing()
    private var focusChanges: NSKeyValueObservation?
    private var offerChanges: Subscription?
    private(set) var isClosed = false

    init(_ canvas: Canvas, services: Services) {
        self.canvas = canvas; self.services = services
        view = CanvasView(canvas); scroll = CanvasScrollView(view)
        window = EditorWindow(contentRect: CGRect(x: 0, y: 0, width: 800, height: 600), styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: true)
        super.init()
        canvas.addToPhotos = { [weak self] in self?.addToPhotos() }
        window.controller = self
        window.delegate = self
        window.isReleasedWhenClosed = false
        window.title = canvas.title
        window.tabbingMode = .disallowed
        window.isRestorable = false   // 否则系统会把窗口画面存进「已保存的应用程序状态」，里面有还没遮挡的原图
        window.collectionBehavior = [.fullScreenPrimary]
        view.onEscape = { [weak self] in self?.requestClose() }
        scroll.onZoom = { [weak canvas] in if canvas?.zoom != $0 { canvas?.zoom = $0 } }
        refreshOffers()   // 先问清有哪些去处再搭界面：默认宽按顶栏上的按钮算
        layOut()
        offerChanges = services.handoff?.changes.observe { [weak self] in self?.refreshOffers() }
    }
    private func layOut() {
        // 空的统一工具栏把红绿灯放到 52 点顶栏的中线上，不必去挪它们。
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.titlebarSeparatorStyle = .none
        window.toolbarStyle = .unified
        window.toolbar = NSToolbar()
        window.acceptsMouseMovedEvents = true
        let root = NSView()
        for view in [topBar, overview, stage] {
            view.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview(view)
        }
        NSLayoutConstraint.activate([topBar.leadingAnchor.constraint(equalTo: root.leadingAnchor), topBar.trailingAnchor.constraint(equalTo: root.trailingAnchor),
                                     topBar.topAnchor.constraint(equalTo: root.topAnchor), topBar.heightAnchor.constraint(equalToConstant: TopBar.height),
                                     overview.leadingAnchor.constraint(equalTo: root.leadingAnchor), stage.leadingAnchor.constraint(equalTo: overview.trailingAnchor), stage.trailingAnchor.constraint(equalTo: root.trailingAnchor),
                                     overview.topAnchor.constraint(equalTo: stage.topAnchor), overview.bottomAnchor.constraint(equalTo: stage.bottomAnchor),
                                     stage.topAnchor.constraint(equalTo: topBar.bottomAnchor), stage.bottomAnchor.constraint(equalTo: root.bottomAnchor)])
        window.contentView = root
        window.contentMinSize = Placement.minimum
        window.initialFirstResponder = view
        // 按钮停用、撤走时系统自己换焦点，不经过 makeFirstResponder，所以盯着属性。
        focusChanges = window.observe(\.firstResponder) { [weak self] _, _ in MainActor.assumeIsolated { self?.placeRing() } }
    }
    // 全屏时系统把带工具栏的标题栏做成单独一条盖在最上面，会挡住顶栏；这段时间先不要工具栏。
    func windowWillEnterFullScreen(_ notification: Notification) { setFullScreen(true) }
    func windowDidExitFullScreen(_ notification: Notification) { setFullScreen(false) }
    func windowDidFailToEnterFullScreen(_ window: NSWindow) { setFullScreen(false) }
    private func setFullScreen(_ isOn: Bool) {
        window.toolbar = isOn ? nil : NSToolbar()
        topBar.hasLights = !isOn
    }

    /// 有哪些屏幕。测试换成固定大小的，默认宽才不随运行的机器变。
    var screens: () -> [(frame: CGRect, visible: CGRect)] = { NSScreen.screens.map { ($0.frame, $0.visibleFrame) } }
    func show(cascade: Int) {
        var image = CGSize(width: canvas.area.width / canvas.backdrop.base.scale, height: canvas.area.height / canvas.backdrop.base.scale)
        func place() {
            window.setFrame(Placement.frame(image: image, bar: topBar.fullWidth, target: canvas.target.flatMap(Placement.locate), cascade: cascade,
                                            screens: screens()) { [window] in window.frameRect(forContentRect: $0) }, display: false)
            window.contentView?.layoutSubtreeIfNeeded()
        }
        place()
        if overview.isShown { image.width += LongOverview.width; place() }   // 概览占去的宽度补回来
        bringForward()
        window.makeFirstResponder(view)
        update()
    }
    /// 到最前并拿到键盘。测试换掉它，不真的显示窗口。
    lazy var bringForward: () -> Void = { [window] in
        if window.isMiniaturized { window.deminiaturize(nil) }
        NSApp.comeForward()
        window.makeKeyAndOrderFront(nil)
    }

    // MARK: 响应链
    var canUndo: Bool { canvas.canUndo || view.typingView != nil }
    var canRedo: Bool { canvas.canRedo || view.typingView?.undoManager?.canRedo == true }
    // 正按着鼠标拖动时不动文档，否则松手会把刚撤销或删掉的对象又放回来。
    func undo() { if view.isDragging { return }; if !view.undoTyping(redo: false) { canvas.undo() }; update() }
    func redo() { if view.isDragging { return }; if !view.undoTyping(redo: true) { canvas.redo() }; update() }

    // MARK: 键盘焦点
    /// 键盘停着的按钮、分段或滑块；在画布上或正在打字时没有。
    private var focused: NSControl? { window.firstResponder as? NSControl }
    private func placeRing() { ring.move(to: focused) }
    /// 离开按钮后回到哪里。
    private var home: NSView { view.typingView ?? view }
    /// 照截图工具栏的做法，Tab 在画布与各按钮之间轮转，空格、回车执行，Esc 回画布。返回是否已处理。
    func handleFocus(_ event: NSEvent) -> Bool {
        // 有焦点的按钮停用或撤走后，焦点落在窗口上，按键就没人接。
        if window.firstResponder === window { window.makeFirstResponder(home) }
        guard event.modifierFlags.isDisjoint(with: [.command, .option, .control]), !view.isDragging, window.firstResponder === view || focused != nil else { return false }
        switch event.keyCode {
        case 48:
            let stops = [home] + topBar.stops + stage.stops, at = stops.firstIndex { $0 === window.firstResponder } ?? 0
            window.makeFirstResponder(stops[(at + (event.modifierFlags.contains(.shift) ? -1 : 1) + stops.count) % stops.count])
        case 49, 36, 76:
            guard let focused, !(focused is NSSlider) else { return false }
            if !event.isARepeat { focused.pressByKey() }
        case 53 where focused != nil: escape(isRepeat: event.isARepeat)
        default: return false
        }
        return true
    }
    /// 一次只退一层：焦点在按钮上时先回画布，选中的、裁剪中的都还在。裁剪条例外，按钮上写着「取消 Esc」。
    func escape(isRepeat: Bool) {
        let isLeaving = focused.map { !stage.isCropping($0) } ?? false
        if focused != nil { window.makeFirstResponder(home) }
        if !isLeaving { view.escape(isRepeat: isRepeat) }
    }

    // MARK: 缩放
    func fit() { scroll.fit() }
    func zoom(to zoom: CGFloat) { scroll.zoom(to: zoom) }
    func zoomIn() { scroll.zoomIn() }
    func zoomOut() { scroll.zoomOut() }

    // MARK: 导出
    /// 复制、保存、交接的唯一出口。文档在调用这一刻定下，之后继续画不影响这一份，也不会让它作废。
    private func compose(_ document: Document) async throws(ActionError) -> ImageRef { try await services.compose(document, on: canvas) }
    /// 复制并继续：窗口与撤销记录都留着。
    func copyImage() { if !canvas.isCropping { _ = startCopy() } }
    private func startCopy() -> Task<Bool, Never> {
        canvas.settle()
        let document = canvas.document
        // 同一份内容正在复制就不重来；内容变了则只写最后一次。
        if let copying, copying.document == document { return copying.task }
        let previous = copying?.task
        previous?.cancel()
        canvas.notice = nil
        canvas.isCopying = true
        let task = Task {
            // 编码停不下来，被取代的那次可能还在做。等它结束再开始，关窗时只需等最后一个。
            _ = await previous?.value
            var error: ActionError?
            do throws(ActionError) {
                guard let clipboard = services.clipboard else { throw .missing(Capability.clipboard.id) }
                let image = try await compose(document)
                defer { image.release() }
                try await clipboard.write(.image(image))
            } catch let failure { error = failure }
            // 已被后来的一次复制取代，界面归它管。
            if Task.isCancelled { return false }
            copying = nil
            canvas.isCopying = false
            report(error, done: tr("已复制"), failed: tr("没有复制"))
            return error == nil
        }
        copying = (task, document)
        return task
    }
    /// 复制成功就关窗，不问要不要保存：图已经在剪贴板里。
    func copyAndClose() {
        guard !canvas.isCropping else { return }
        leavingCopy = (startCopy(), canvas.document)
        guard closing == nil else { return }
        closing = Task {
            // 等待期间改过又按了一次，以后来的那次为准。
            while let (copy, document) = leavingCopy {
                leavingCopy = nil
                // 复制失败，或等待期间又画了东西，就留在画布上。
                if await copy.value, await settleWork(), canvas.document == document { close() }
            }
            closing = nil
        }
    }
    func save() {
        guard saving == nil, !isSaving, !canvas.isCropping else { return }
        saving = Task {
            do throws(ActionError) { try await saveImage() } catch { reportSaving(error) }
            saving = nil
        }
    }
    /// 窗口里另存，以及停用、退出时统一保存都走这里。只标记已保存，不关窗。
    func saveImage() async throws(ActionError) {
        guard let files = services.files else { throw .missing(Capability.imageFiles.id) }
        guard !isSaving else { throw .failed(.file, tr("「\(canvas.title)」的保存面板还开着")) }
        isSaving = true
        defer { isSaving = false; if canvas.notice == Self.panelOpen { canvas.notice = nil } }   // 面板收起了，这句话就不对了
        // 裁剪框存成了才确认：先写进文档的话内容版本就变了，取消或存不进去时，逐项处理窗会找不到这一项，当成已经处理。
        canvas.finishInput()
        let crop = canvas.cropping, version = canvas.source.current, document = canvas.cropped, image = try await compose(document)
        defer { image.release() }
        savedURL = try await files.save(image, suggestedName: canvas.fileName).url
        if canvas.cropping == crop { canvas.applyCrop() }
        canvas.markSaved(document)
        // 面板开着时只动了裁剪框，版本不会自己变；不往前走一次，存好的这一份会被说成没有保存成功。
        if canvas.isDirty, version.isCurrent { canvas.source.advance() }
        report(nil, done: tr("已保存"), failed: "")
        update()
    }
    func handOff(_ action: ActionDescriptor) {
        guard !canvas.isCropping else { return }
        canvas.settle()
        deliver(action, canvas.document)
    }
    /// 只交出屏幕位置。预览、说明与确认由接收方显示；取消或失败都留在原画布（XFR-03）。
    func startLive(_ action: ActionDescriptor) { if canvas.target != nil, !canvas.isCropping { deliver(action, nil) } }
    /// - Parameter document: 要合成后交出去的内容；nil 即只交屏幕位置。
    private func deliver(_ action: ActionDescriptor, _ document: Document?) {
        guard delivering == nil, let handoff = services.handoff else { return }
        let version = document == nil ? nil : canvas.source.current, target = Placement.cropped(canvas.target, to: document?.crop)
        let (accepted, accept) = AsyncStream<Never>.makeStream()
        canvas.notice = nil
        canvas.delivering = document == nil ? tr("正在打开「\(action.title)」…") : tr("正在交给「\(action.title)」…")
        isRefused = false
        delivering = (Task {
            var error: ActionError?
            do throws(ActionError) {
                let input = if let document { Content.image(try await compose(document)) } else { Content.empty }
                defer { input.release() }
                // 受理发生在 perform 第一次挂起之前，对方那时已另有一份图。等在 `accepted` 上的一方要到那之后才轮得到，不会抢先关窗。
                accept.finish()
                try await handoff.perform(action.id, at: .editorToolbar, input: input, version: version, target: target).release()
            } catch let failure { error = failure }
            accept.finish()
            if document == nil, error == .stale { error = .failed(.capture, tr("原来的屏幕位置已经不在")) }
            delivering = nil
            canvas.delivering = nil
            isRefused = error != nil && error != .cancelled
            if let error, !Task.isCancelled { report(error, failed: tr("没有完成「\(action.title)」")) }   // 办成了对方自己有动静，这里不再提示
            if error == nil, action.replacesSource, let document { giveWay(to: document) }
        }, accepted)
    }
    /// 接收方已在显示这张图，这扇窗收起。不问要不要保存：标注都合成在对方那张里。交接期间又改过，或有事没办完，就留着。
    private func giveWay(to document: Document) {
        guard closing == nil else { return }
        closing = Task {
            if await settleWork(), !Task.isCancelled, !canvas.isCropping, canvas.document == document { close() }
            closing = nil
        }
    }
    private func report(_ error: ActionError?, done: String = "", failed: String = "", remedy: Remedy? = nil) {
        guard error != .cancelled else { return }
        show(.init(text: error.map { tr("\(failed)：\(Self.text(for: $0))") } ?? done, isFailure: error != nil), remedy)
    }
    static let panelOpen = Canvas.Notice(text: tr("保存面板还开着"), isFailure: true)
    private func reportSaving(_ error: ActionError) {
        // 换个地方存或再试一次能解决的才给按钮。
        let isFixable = if case .failed(let code, _) = error { code == .diskFull || code == .file } else { false }
        report(error, failed: tr("没有保存"), remedy: isFixable ? .saveAgain : nil)
    }
    private func show(_ notice: Canvas.Notice, _ remedy: Remedy? = nil) {
        self.remedy = remedy.map { (notice, $0) }
        fading?.cancel()
        fading = canvas.show(notice, in: window)
    }
    func remedy(for notice: Canvas.Notice) -> Remedy? { remedy?.notice == notice ? remedy?.value : nil }
    static func text(for error: ActionError) -> String {
        switch error {
        case .failed(.diskFull, _): tr("磁盘已满")
        case .failed(_, let text), .needsSetup(let text): text
        case .stale: tr("内容或目标变了")
        case .busy: tr("先结束正在进行的任务")
        case .disabled, .missing: tr("功能未开启")
        case .needsPermission: tr("缺少权限，在「\(Permission.settingsPath)」里允许")
        case .cancelled, .notAccepted: tr("现在不能这样做")
        }
    }
    private func refreshOffers() {
        guard let handoff = services.handoff else { return }
        let offers = handoff.actions(at: .editorToolbar, for: .image, target: canvas.target)
        let live = canvas.target.map { handoff.actions(at: .editorToolbar, for: .empty, target: $0) } ?? []
        // 任何会话的动静都会通知到这里，没变就不刷新界面。
        if offers.map(\.id) != canvas.offers.map(\.id) { canvas.offers = offers }
        if live.map(\.id) != canvas.liveOffers.map(\.id) { canvas.liveOffers = live }
    }

    // MARK: 打开另一张图
    func pickImage() {
        guard opening == nil, let files = services.files else { return }
        opening = Task {
            defer { opening = nil }
            guard let url = await chooseFile() else { return true }
            return await open(url.deletingPathExtension().lastPathComponent, failed: { _ in tr("打不开「\(url.lastPathComponent)」") }, .pickAnother) { () async throws(ActionError) in
                try await files.load(FileRef(url, grant: .openPanel))
            }
        }
    }
    func openClipboard() {
        guard opening == nil, let clipboard = services.clipboard else { return }
        opening = Task {
            defer { opening = nil }
            // `.clipboard` 即空或类型不符。图在、只是读不出或开不了窗的，要说真正的原因。
            return await open(nil, failed: { if case .failed(.clipboard, _) = $0 { tr("剪贴板里没有图片") } else { tr("没有打开：\(Self.text(for: $0))") } }, .pickImage) { () async throws(ActionError) in
                guard case .image(let image) = try await clipboard.read([.image]) else { throw .failed(.clipboard, tr("剪贴板里没有图片")) }
                return image
            }
        }
    }
    private func open(_ name: String?, failed: (ActionError) -> String, _ remedy: Remedy, _ read: () async throws(ActionError) -> ImageRef) async -> Bool {
        canvas.notice = nil
        do throws(ActionError) {
            try await openAnother(read(), name)
            return true
        } catch {
            if error != .cancelled { show(.init(text: failed(error), isFailure: true), remedy) }
            return false
        }
    }
    /// 系统能解码的图片格式，与 `ImageFiles.pick()` 列出的一致。只写 `.image` 会让 SVG 也选得中，选完才报打不开。
    static let imageTypes = (CGImageSourceCopyTypeIdentifiers() as? [String] ?? []).compactMap { UTType($0) }.filter { $0.conforms(to: .image) }
    /// 自己开而不用 `ImageFiles.pick()`：打不开时要说出是哪个文件，它只给图像。Task 取消（停用、退出）时收起。
    private func showOpenPanel() async -> URL? {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = Self.imageTypes
        let response = await withTaskCancellationHandler {
            if Task.isCancelled { return NSApplication.ModalResponse.cancel }
            return await withCheckedContinuation { done in panel.beginSheetModal(for: window) { done.resume(returning: $0) } }
        } onCancel: { Task { @MainActor in panel.cancel(nil) } }
        return response == .OK ? panel.url : nil
    }

    // MARK: 未保存清单
    /// 没有未保存的修改就是 nil。
    var unsaved: UnsavedItem? {
        guard canvas.isDirty else { return nil }
        return UnsavedItem(id: canvas.source.current, title: canvas.title, save: { [self] () async throws(ActionError) in try await saveImage() },
                           detail: tr("编辑中"), thumbnail: thumbnail.image(of: canvas), savedLocation: { [self] in canvas.isDirty ? nil : savedURL },
                           reveal: { [weak self] in if let self, !isClosed { bringForward() } })
    }

    // MARK: 关闭
    func windowShouldClose(_ sender: NSWindow) -> Bool { requestClose(); return false }
    /// 标题栏圆点里的小点：系统对「有未保存修改」的通用表示。
    func windowDidUpdate(_ notification: Notification) { update() }
    private func update() { if window.isDocumentEdited != canvas.isDirty { window.isDocumentEdited = canvas.isDirty } }

    /// 有未保存修改就先问。再按一次关闭或 Esc 不会另开一轮，也不等于放弃。
    func requestClose() {
        guard closing == nil else { return }
        closing = Task {
            if await mayClose(), !Task.isCancelled { close() }
            closing = nil
        }
    }
    /// 等途中的工作有着落，返回能不能关窗。没办成就留下，让用户看到原因。
    private func settleWork() async -> Bool {
        repeat {
            // 被后来的一次复制取代不算没办成，接着等后来的那次。
            if let copying, await !copying.task.value, self.copying == nil { return false }
            // 只等到对方受理。它要做多久、要不要授权，都不该拖住这扇窗口（XFR-05）。
            if let delivering {
                for await _ in delivering.accepted {}
                if isRefused { return false }
            }
            if Task.isCancelled { return false }
        } while copying != nil
        if let opening, await !opening.value { return false }
        if isSaving || saving != nil {
            show(Self.panelOpen)
            return false
        }
        return true
    }
    static let unsavedDetail = tr(key: .init("editor.unsaved.detail", defaultValue: "不保存就会丢失。", comment: "关编辑窗时的询问，丢的是修改，不是图片"))
    private func mayClose() async -> Bool {
        canvas.settle()
        guard await settleWork() else { return false }
        guard canvas.isDirty else { return true }
        let alert = NSAlert()
        alert.messageText = tr("保存这张图的修改？")
        alert.informativeText = Self.unsavedDetail
        // 系统从右往左摆：最先加的是默认按钮。
        let save = alert.addButton(withTitle: tr("保存…")), cancel = alert.addButton(withTitle: tr("取消")), discard = alert.addButton(withTitle: tr("不保存"))
        cancel.keyEquivalent = "\u{1b}"
        discard.hasDestructiveAction = true
        discard.keyEquivalent = "\u{8}"; discard.keyEquivalentModifierMask = .command   // 连按回车不会丢内容
        // 按是哪个按钮判断，不按第几个；窗口被别处收起时哪个都不是，当成取消。
        let response = await ask(alert), chosen = alert.buttons.first { $0.tag == response.rawValue }
        if chosen === discard { return true }
        guard chosen === save else { return false }
        do throws(ActionError) { try await saveImage(); return !canvas.isDirty } catch { reportSaving(error); return false }
    }
    /// 不阻塞主线程；Task 取消（停用、退出）时收起并按「取消」返回。
    private func ask(_ alert: NSAlert) async -> NSApplication.ModalResponse {
        await withTaskCancellationHandler {
            if Task.isCancelled { return .cancel }
            return await withCheckedContinuation { done in alert.beginSheetModal(for: window) { done.resume(returning: $0) } }
        } onCancel: { Task { @MainActor [window] in if alert.window.sheetParent === window { window.endSheet(alert.window, returnCode: .cancel) } } }
    }
    /// 收窗，释放底图与撤销记录，并取消还在途中的工作。立即返回；工作真正停下要另等 `finishWork()`。
    func close() {
        guard !isClosed else { return }
        isClosed = true
        offerChanges = nil
        [closing, saving, delivering?.task].forEach { $0?.cancel() }   // 已受理的交接由对方自己做完，这里只是不再等
        preparingPhoto?.cancel()
        photoService?.delegate = nil
        photoService = nil
        copying?.task.cancel()
        opening?.cancel()
        fading?.cancel()
        // 询问窗先于父窗口收掉，不让它在窗口关了之后还留在屏幕上。
        if let sheet = window.attachedSheet { window.endSheet(sheet, returnCode: .cancel) }
        window.delegate = nil
        window.close()
        window.contentView = nil
        canvas.close()
        onClose()
    }
    /// 关窗之后调用。全部结束，账本上才会归零。
    func finishWork() async {
        await preparingPhoto?.value
        await closing?.value
        await saving?.value
        await delivering?.task.value
        _ = await copying?.task.value
        _ = await opening?.value
        await canvas.finishWork()
    }
}
extension EditorController: NSSharingServiceDelegate {
    /// 只交出当下用户确认的合成图，不读取照片图库，也不覆盖原稿。
    private func addToPhotos() {
        guard preparingPhoto == nil, photoService == nil, window.attachedSheet == nil,
              !canvas.isCropping, canvas.filtering == nil else { return }
        canvas.settle()
        let version = canvas.source.current, document = canvas.document
        let alert = NSAlert()
        alert.messageText = tr("将当前图片添加到「照片」？")
        alert.informativeText = tr("这会在图库中保存一份副本，可能同步到 iCloud。请在「照片」中打开副本，点「编辑」后手动清理。可用工具取决于系统和地区。")
        alert.addButton(withTitle: tr("取消"))
        alert.addButton(withTitle: tr("添加副本"))
        preparingPhoto = Task {
            defer { preparingPhoto = nil }
            guard await ask(alert) == .alertSecondButtonReturn, !isClosed, version.isCurrent else { return }
            do throws(ActionError) {
                let image = try await compose(document)
                defer { image.release() }
                guard !isClosed, version.isCurrent, !Task.isCancelled else { return }
                let item = NSImage(cgImage: try image.cgImage(), size: image.pointSize)
                guard let service = NSSharingService(named: .addToIPhoto), service.canPerform(withItems: [item]) else {
                    throw .failed(.image, tr("「照片」不可用，请先保存图片再手动导入"))
                }
                photoService = service
                service.delegate = self
                service.perform(withItems: [item])
            } catch { report(error, failed: tr("没有添加到「照片」")) }
        }
    }

    func sharingService(_ sharingService: NSSharingService, didShareItems items: [Any]) {
        photoService = nil
        if !isClosed { show(.init(text: tr("已添加，请在「照片」中编辑副本"))) }
    }

    func sharingService(_ sharingService: NSSharingService, didFailToShareItems items: [Any], error: any Error) {
        photoService = nil
        if !isClosed { show(.init(text: tr("没有添加到「照片」"), isFailure: true)) }
    }
}

@MainActor extension EditorController.Services {
    func compose(_ document: Document, on canvas: Canvas) async throws(ActionError) -> ImageRef {
        guard canvas.filtering == nil else { throw .busy(nil, nil) }
        return try await owner.run(tr("合成标注"), work: { [owner, base = canvas.backdrop.base] in
            try Composer.make(document, base: base, owner: owner)
        }, commit: { $0 })
    }
}
extension Canvas {
    /// 换上这条提示。返回的任务到时把它撤下；失败的留着，没有任务。
    func show(_ notice: Notice, in window: NSWindow) -> Task<Void, Never>? {
        self.notice = notice
        // 提示在画布底部，旁白用户看不到变化，主动念一遍。
        NSAccessibility.post(element: window, notification: .announcementRequested, userInfo: [.announcement: notice.text, .priority: NSAccessibilityPriorityLevel.high.rawValue])
        return notice.isFailure ? nil : Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.5))
            if !Task.isCancelled, self?.notice == notice { self?.notice = nil }
        }
    }
}
extension NSControl {
    /// 键盘停在上面时按空格或回车。
    func pressByKey() {
        if let segments = self as? NSSegmentedControl { segments.selectedSegment = (segments.selectedSegment + 1) % segments.segmentCount }
        sendAction(action, to: target)
    }
}
/// 未保存清单上的缩略图，盖住的内容在这里也是盖住的。清单每半秒取一次，所以缩好存着；它自带像素，不借用底图。
@MainActor final class Thumbnail {
    private var made: (document: Document, image: CGImage)?
    func image(of canvas: Canvas) -> CGImage? {
        let document = canvas.document, area = document.crop ?? canvas.full
        if let made, made.document == document { return made.image }
        guard let small = canvas.miniature(document, area, CGSize(width: 112, height: 72), fills: true) else { return nil }
        if canvas.isPixelationCurrent { made = (document, small) }   // 马赛克还没算好时先不存
        return small
    }
}
/// 窗口放在哪里。从选区来的，图像中心对准原来的位置；放不下就缩小，始终留在一块屏幕的可用范围里。
@MainActor enum Placement {
    static let minimum = CGSize(width: 600, height: 360)
    private static let margins = CanvasScrollView.margins

    /// - Parameters:
    ///   - bar: 顶栏的按钮全部摆在外面要多宽。
    ///   - target: 原位置，AppKit 全局坐标。
    static func frame(image: CGSize, bar: CGFloat, target: CGRect?, cascade: Int, screens: [(frame: CGRect, visible: CGRect)], outer: (CGRect) -> CGRect) -> CGRect {
        let center = target.map { CGPoint(x: $0.midX, y: $0.midY) }
        let room = (screens.first { screen in center.map(screen.frame.contains) == true } ?? screens.first)?.visible ?? CGRect(x: 0, y: 0, width: 1280, height: 800)
        let content = CGSize(width: max(bar, image.width + margins.left + margins.right), height: max(minimum.height, image.height + TopBar.height + margins.top + margins.bottom))
        var frame = outer(CGRect(origin: .zero, size: content))
        frame.size = CGSize(width: min(frame.width, room.width), height: min(frame.height, room.height))
        if let center {
            // 图像在窗口里偏下：上面是顶栏和放样式条的留白。
            let middle = margins.bottom + (content.height - TopBar.height - margins.top - margins.bottom) / 2
            frame.origin = CGPoint(x: center.x - frame.width / 2, y: center.y - middle)
        } else {
            let step = CGFloat(cascade % 8) * 24
            frame.origin = CGPoint(x: room.midX - frame.width / 2 + step, y: room.midY - frame.height / 2 - step)
        }
        frame.origin = frame.origin.clamped(to: CGRect(from: room.origin, to: CGPoint(x: room.maxX - frame.width, y: room.maxY - frame.height)))
        return frame
    }
    /// 位置只是摆放提示，找不到就当没有。
    static func locate(_ target: ScreenTarget) -> CGRect? {
        func frame(_ display: ScreenTarget.Display) -> CGRect? {
            NSScreen.screens.first { ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID) == display.id }?.frame
        }
        switch target {
        case .display(let display): return frame(display)
        case .region(let rect, let display):
            return frame(display).map { CGRect(x: $0.minX + rect.minX / display.scale, y: $0.maxY - rect.maxY / display.scale, width: rect.width / display.scale, height: rect.height / display.scale) }
        case .window(let window):
            // 只读位置，不需要录屏授权。这里的原点在主屏左上角。
            guard let info = (CGWindowListCopyWindowInfo(.optionIncludingWindow, window.number) as? [[CFString: Any]])?.first, info[kCGWindowOwnerPID] as? Int32 == window.processID,
                  let bounds = info[kCGWindowBounds] as? NSDictionary, let rect = CGRect(dictionaryRepresentation: bounds), let main = NSScreen.screens.first else { return nil }
            return CGRect(x: rect.minX, y: main.frame.maxY - rect.maxY, width: rect.width, height: rect.height)
        }
    }
    /// 本应用自己的一扇窗口，以及它所在屏幕的可见区域。窗口已关、屏幕已断就是 nil；藏着的窗口仍算在。
    static func host(_ target: ScreenTarget) -> (window: NSWindow, area: CGRect)? {
        guard case .window(let wanted) = target, wanted.processID == ProcessInfo.processInfo.processIdentifier, let window = NSApp.window(withWindowNumber: Int(wanted.number)) else { return nil }
        func overlap(_ screen: NSScreen) -> CGFloat { let shared = screen.frame.intersection(window.frame); return shared.width * shared.height }
        // 藏起来的窗口问不出 `screen`，按位置找。
        guard let screen = NSScreen.screens.max(by: { overlap($0) < overlap($1) }), overlap(screen) > 0 else { return nil }
        return (window, screen.visibleFrame)
    }
    /// 裁剪之后，图像对应的屏幕位置也跟着缩小。
    static func cropped(_ target: ScreenTarget?, to crop: CGRect?) -> ScreenTarget? {
        guard let crop, case .region(let rect, let display) = target else { return target }
        return .region(crop.offsetBy(dx: rect.minX, dy: rect.minY), on: display)
    }
}
