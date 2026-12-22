import AppKit
import Contracts
import SwiftUI

/// 撤销、重做、复制走响应链：主菜单的 ⌘Z、⇧⌘Z、⌘C 不论焦点在画布、输入框还是工具栏，最终都到这里。
final class EditorWindow: NSWindow {
    weak var controller: EditorController?
    @objc func undo(_ sender: Any?) { controller?.undo() }
    @objc func redo(_ sender: Any?) { controller?.redo() }
    @objc func copy(_ sender: Any?) { controller?.copyImage() }
    /// 焦点在工具栏上时按 Esc，与在画布上一样逐层退出。
    override func cancelOperation(_ sender: Any?) { controller?.view.escape(isRepeat: NSApp.currentEvent?.type == .keyDown && NSApp.currentEvent?.isARepeat == true) }
    override func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(undo): controller?.canUndo == true
        case #selector(redo): controller?.canRedo == true
        case #selector(copy(_:)): true
        default: super.validateMenuItem(item)
        }
    }
    /// 主菜单里没有的几个组合键。
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if super.performKeyEquivalent(with: event) { return true }
        guard let controller, attachedSheet == nil, event.modifierFlags.intersection([.command, .option, .control]) == .command else { return false }
        switch event.charactersIgnoringModifiers {
        case "s": controller.save()
        case "\r", "\u{3}": controller.copyAndClose()
        case "=", "+": controller.zoomIn()
        case "-": controller.zoomOut()
        case "0": controller.zoom(to: 1)
        case "9": controller.fit()
        default: return false
        }
        return true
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
    private var copying: (task: Task<Bool, Never>, document: Document)?
    /// 正在交接。`accepted` 在对方受理（或没有成功）时结束；整个任务则要等对方做完，可能很久。
    private var delivering: (task: Task<Void, Never>, accepted: AsyncStream<Never>)?
    /// 上一次交接没有成功，不含用户自己取消的。
    private var isRefused = false
    private var saving: Task<Void, Never>?, closing: Task<Void, Never>?
    private var isSaving = false
    private var offerChanges: Subscription?
    private(set) var isClosed = false

    init(_ canvas: Canvas, services: Services) {
        self.canvas = canvas; self.services = services
        view = CanvasView(canvas); scroll = CanvasScrollView(view)
        window = EditorWindow(contentRect: CGRect(x: 0, y: 0, width: 800, height: 600), styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: true)
        super.init()
        window.controller = self
        window.delegate = self
        window.isReleasedWhenClosed = false
        window.title = canvas.title
        window.tabbingMode = .disallowed
        window.isRestorable = false   // 否则系统会把窗口画面存进「已保存的应用程序状态」，里面有还没遮挡的原图
        window.collectionBehavior = [.fullScreenPrimary]
        view.onEscape = { [weak self] in self?.requestClose() }
        scroll.onZoom = { [weak canvas] in if canvas?.zoom != $0 { canvas?.zoom = $0 } }
        layOut()
        offerChanges = services.handoff?.changes.observe { [weak self] in self?.refreshOffers() }
        refreshOffers()
    }
    private func layOut() {
        let bars: [(NSView, CGFloat)] = [
            (NSHostingView(rootView: ToolBar(canvas: canvas, commands: self)), ToolBar.height), (Hairline(), 1),
            (NSHostingView(rootView: StyleBar(canvas: canvas)), StyleBar.height), (Hairline(), 1),
        ], footer: [(NSView, CGFloat)] = [(Hairline(), 1), (NSHostingView(rootView: StatusBar(canvas: canvas, commands: self)), StatusBar.height)]
        let root = NSView()
        var top = root.topAnchor
        for (view, height) in bars + [(scroll, 0)] + footer {
            // 高度固定、宽度随窗口：不让 SwiftUI 的理想尺寸反过来撑大窗口。
            (view as? any SizingHost)?.sizingOptions = []
            view.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview(view)
            NSLayoutConstraint.activate([view.topAnchor.constraint(equalTo: top), view.leadingAnchor.constraint(equalTo: root.leadingAnchor), view.trailingAnchor.constraint(equalTo: root.trailingAnchor)])
            if height > 0 { view.heightAnchor.constraint(equalToConstant: height).isActive = true }
            top = view.bottomAnchor
        }
        top.constraint(equalTo: root.bottomAnchor).isActive = true
        window.contentView = root
        window.contentMinSize = Placement.minimum
        window.initialFirstResponder = view
    }

    func show(cascade: Int) {
        let image = CGSize(width: canvas.area.width / canvas.backdrop.base.scale, height: canvas.area.height / canvas.backdrop.base.scale)
        window.setFrame(Placement.frame(image: image, target: canvas.target.flatMap(Placement.locate), cascade: cascade,
                                        screens: NSScreen.screens.map { ($0.frame, $0.visibleFrame) }) { [window] in window.frameRect(forContentRect: $0) }, display: false)
        NSApp.comeForward()
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(view)
        update()
    }

    // MARK: 响应链
    var canUndo: Bool { canvas.canUndo || view.typingView != nil }
    var canRedo: Bool { canvas.canRedo || view.typingView?.undoManager?.canRedo == true }
    // 正按着鼠标拖动时不动文档，否则松手会把刚撤销或删掉的对象又放回来。
    func undo() { if view.isDragging { return }; if !view.undoTyping(redo: false) { canvas.undo() }; update() }
    func redo() { if view.isDragging { return }; if !view.undoTyping(redo: true) { canvas.redo() }; update() }

    // MARK: 缩放
    func fit() { scroll.fit() }
    func zoom(to zoom: CGFloat) { scroll.zoom(to: zoom) }
    func zoomIn() { scroll.zoomIn() }
    func zoomOut() { scroll.zoomOut() }

    // MARK: 导出
    /// 复制、保存、交接的唯一出口。文档在调用这一刻定下，之后继续画不影响这一份，也不会让它作废。
    private func compose(_ document: Document) async throws(ActionError) -> ImageRef {
        try await services.owner.run("合成标注", work: { [owner = services.owner, base = canvas.backdrop.base] in
            try Composer.make(document, base: base, owner: owner)
        }, commit: { $0 })
    }
    /// 复制并继续：窗口与撤销记录都留着。
    func copyImage() { _ = startCopy() }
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
            report(error, done: "已复制，可以继续编辑", failed: "没有复制")
            return error == nil
        }
        copying = (task, document)
        return task
    }
    func copyAndClose() {
        guard closing == nil else { return }
        let copy = startCopy(), document = canvas.document
        closing = Task {
            // 复制失败，或等待期间又画了东西，就留在画布上。
            if await copy.value, await settleWork(), canvas.document == document { close() }
            closing = nil
        }
    }
    func save() {
        guard saving == nil, !isSaving else { return }
        saving = Task {
            do throws(ActionError) { try await saveImage() } catch { report(error, done: "", failed: "没有保存") }
            saving = nil
        }
    }
    /// 窗口里另存，以及停用、退出时统一保存都走这里。只标记已保存，不关窗。
    func saveImage() async throws(ActionError) {
        guard let files = services.files else { throw .missing(Capability.imageFiles.id) }
        guard !isSaving else { throw .failed(.file, "「\(canvas.title)」的保存面板还开着，请先完成它") }
        isSaving = true
        defer { isSaving = false }
        canvas.settle()
        let document = canvas.document, image = try await compose(document)
        defer { image.release() }
        _ = try await files.save(image, suggestedName: canvas.fileName)
        canvas.markSaved(document)
        report(nil, done: "已保存", failed: "")
        update()
    }
    func handOff(_ action: ActionDescriptor) { canvas.settle(); deliver(action, canvas.document) }
    /// 只交出屏幕位置。预览、说明与确认由接收方显示；取消或失败都留在原画布（XFR-03）。
    func startLive(_ action: ActionDescriptor) { if canvas.target != nil { deliver(action, nil) } }
    /// - Parameter document: 要合成后交出去的内容；nil 即只交屏幕位置。
    private func deliver(_ action: ActionDescriptor, _ document: Document?) {
        guard delivering == nil, let handoff = services.handoff else { return }
        let version = document == nil ? nil : canvas.source.current, target = Placement.cropped(canvas.target, to: document?.crop)
        let (accepted, accept) = AsyncStream<Never>.makeStream()
        canvas.notice = nil
        canvas.delivering = document == nil ? "正在打开「\(action.title)」…" : "正在交给「\(action.title)」…"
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
            if document == nil, error == .stale { error = .failed(.capture, "原来的屏幕位置已经不在，请重新框选") }
            delivering = nil
            canvas.delivering = nil
            isRefused = error != nil && error != .cancelled
            if !Task.isCancelled { report(error, done: "已交给「\(action.title)」", failed: "没有完成「\(action.title)」") }
        }, accepted)
    }
    private func report(_ error: ActionError?, done: String, failed: String) {
        guard error != .cancelled else { return }
        canvas.notice = .init(text: error.map { "\(failed)：\(Self.text(for: $0))" } ?? done, isFailure: error != nil)
        // 状态栏在角落里，旁白用户看不到变化，主动念一遍。
        NSAccessibility.post(element: window, notification: .announcementRequested, userInfo: [.announcement: canvas.notice!.text, .priority: NSAccessibilityPriorityLevel.high.rawValue])
    }
    private static func text(for error: ActionError) -> String {
        switch error {
        case .failed(_, let text), .needsSetup(let text): text
        case .stale: "图像刚才又有改动，请再试一次"
        case .busy: "它正在使用中，请稍后再试"
        case .disabled, .missing: "这项功能没有启用"
        case .needsPermission: "缺少它需要的系统授权"
        case .cancelled, .notAccepted: "这张图不能这样处理"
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
        if isSaving || saving != nil {
            canvas.notice = .init(text: "保存面板还开着，请先完成或取消它", isFailure: true)
            return false
        }
        return true
    }
    private func mayClose() async -> Bool {
        canvas.settle()
        guard await settleWork() else { return false }
        guard canvas.isDirty else { return true }
        let alert = NSAlert()
        alert.messageText = "关闭前要保存「\(canvas.title)」的修改吗？"
        alert.informativeText = "不保存的话，这次的标注无法恢复。"
        alert.addButton(withTitle: "保存…")
        let discard = alert.addButton(withTitle: "不保存")
        discard.hasDestructiveAction = true
        discard.keyEquivalent = "\u{8}"; discard.keyEquivalentModifierMask = .command   // 连按回车不会丢内容
        alert.addButton(withTitle: "取消").keyEquivalent = "\u{1b}"
        switch await ask(alert) {
        case .alertFirstButtonReturn:
            do throws(ActionError) { try await saveImage(); return !canvas.isDirty } catch { report(error, done: "", failed: "没有保存"); return false }
        case .alertSecondButtonReturn: return true
        default: return false
        }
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
        copying?.task.cancel()
        // 询问窗先于父窗口收掉，不让它在窗口关了之后还留在屏幕上。
        if let sheet = window.attachedSheet { window.endSheet(sheet, returnCode: .cancel) }
        window.delegate = nil
        window.close()
        window.contentView = nil   // 工具栏强引用着本对象，在这里断开
        canvas.close()
        onClose()
    }
    /// 关窗之后调用。全部结束，账本上才会归零。
    func finishWork() async {
        await closing?.value
        await saving?.value
        await delivering?.task.value
        _ = await copying?.task.value
        await canvas.finishWork()
    }
}
/// `NSHostingView` 是泛型类，借一个协议统一设置。
@MainActor private protocol SizingHost: AnyObject { var sizingOptions: NSHostingSizingOptions { get set } }
extension NSHostingView: SizingHost {}

/// 分隔线。不用 `NSBox`：它按布局前的尺寸猜横竖，猜成竖线会把整扇窗口压成 1 点宽。
private final class Hairline: NSView {
    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() { layer?.backgroundColor = NSColor.separatorColor.cgColor }
}

/// 窗口放在哪里。从选区来的，图像中心对准原来的位置；放不下就缩小，始终留在一块屏幕的可用范围里。
@MainActor enum Placement {
    static let minimum = CGSize(width: 520, height: 320)
    private static let bars = ToolBar.height + StyleBar.height + StatusBar.height + 3

    /// - Parameter target: 原位置，AppKit 全局坐标。
    static func frame(image: CGSize, target: CGRect?, cascade: Int, screens: [(frame: CGRect, visible: CGRect)], outer: (CGRect) -> CGRect) -> CGRect {
        let center = target.map { CGPoint(x: $0.midX, y: $0.midY) }
        let room = (screens.first { screen in center.map(screen.frame.contains) == true } ?? screens.first)?.visible ?? CGRect(x: 0, y: 0, width: 1280, height: 800)
        let content = CGSize(width: max(minimum.width, 640, image.width + CanvasScrollView.padding * 2), height: max(minimum.height, image.height + CanvasScrollView.padding * 2 + bars))
        var frame = outer(CGRect(origin: .zero, size: content))
        frame.size = CGSize(width: min(frame.width, room.width), height: min(frame.height, room.height))
        if let center {
            // 画布区在内容里偏下：上面是两条工具栏，下面是状态栏。
            let canvasMid = StatusBar.height + 1 + (content.height - bars) / 2
            frame.origin = CGPoint(x: center.x - frame.width / 2, y: center.y - canvasMid)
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
    /// 裁剪之后，图像对应的屏幕位置也跟着缩小。
    static func cropped(_ target: ScreenTarget?, to crop: CGRect?) -> ScreenTarget? {
        guard let crop, case .region(let rect, let display) = target else { return target }
        return .region(crop.offsetBy(dx: rect.minX, dy: rect.minY), on: display)
    }
}
