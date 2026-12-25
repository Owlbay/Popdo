import AppKit
import CommandRouting
import Contracts
@testable import MacToolkit
import Testing

@Suite struct 面板收不收起 {
    /// 逐个送事件，返回第几个让它收起；都没有就是 nil。
    private func closes(_ events: PanelDismissal.Event...) -> Int? {
        var state = PanelDismissal()
        return events.firstIndex { state.receive($0) }
    }
    private let away = PanelDismissal.Event.resigned(isMouseDown: false, keeps: false), pressed = PanelDismissal.Event.resigned(isMouseDown: true, keeps: false)

    @Test func 没按着鼠标_失去键盘就收起() { #expect(closes(away) == 0) }
    /// 从访达开始拖：按下在先，失去键盘在后。
    @Test func 先按下后失去键盘_等拖入() {
        #expect(closes(pressed) == nil)
        #expect(closes(pressed, .released) == 1)                                    // 只是点了别处
        #expect(closes(pressed, .entered, .exited, .released) == 3)                 // 路过，在外面松手
        #expect(closes(pressed, .entered, .dropped, .released, .ended) == nil)      // 放进来
        #expect(closes(pressed, .entered, .released, .dropped, .ended) == nil)      // 松手的通知比放入早到
        #expect(closes(pressed, .entered, .released, .ended) == 3)                  // 在面板上松手，但没有能收的
        #expect(closes(pressed, .entered, .released, .exited) == 3)
        #expect(closes(pressed, .entered, .exited, .entered, .dropped, .ended) == nil)
        #expect(closes(pressed, .entered, .exited, .ended) == 3)                    // 没等到松手的通知，整个拖动结束也算
        #expect(closes(pressed, .becameKey, .released) == nil)                      // 又点回面板
    }
    /// 倒过来：失去键盘那一刻还没有按下，分不出是要拖还是走开了，照走开算；之后再按下、松开都不该再有动静。
    @Test func 先失去键盘后按下_当场收起_之后不再动() {
        var state = PanelDismissal()
        #expect(state.receive(away) && !state.isWaiting)
        for event in [PanelDismissal.Event.entered, .exited, .released, .ended] { #expect(!state.receive(event) && !state.isWaiting) }
    }
    @Test func 正看着交入的内容_失去键盘不收() {
        for isMouseDown in [true, false] { #expect(closes(.resigned(isMouseDown: isMouseDown, keeps: true), .released, .entered, .exited, .ended) == nil) }
    }
    @Test func 只在等的时候听鼠标() {
        var state = PanelDismissal()
        func waits(_ event: PanelDismissal.Event) -> Bool { _ = state.receive(event); return state.isWaiting }
        #expect(!state.isWaiting && !waits(.entered) && waits(pressed) && waits(.entered) && waits(.exited) && waits(.entered) && !waits(.dropped))
    }
}

/// 自己拨的鼠标。
@MainActor final class FakeMouse: MouseWatch {
    var isDown = false, isOverOwnWindow = false
    /// 正听着松开的有几处。
    private(set) var listeners = 0
    private var body: (() -> Void)?
    func onRelease(_ body: @escaping @MainActor () -> Void) -> Subscription {
        listeners += 1; self.body = body
        return Subscription { [weak self] in self?.listeners -= 1 }
    }
    /// 与系统一样：在自己窗口里松手，监听收不到。
    func release() { isDown = false; if listeners > 0, !isOverOwnWindow { body?() } }
}

/// 面板造出来、打开，但不上屏。
@MainActor @Suite final class 失去键盘时的面板 {
    private let mouse = FakeMouse(), board = NSPasteboard(name: .init("intake.\(UUID().uuidString)")), panel: SearchPanel, model: IntakeModel
    init() {
        let center = CommandRouter.stub(), board = board
        model = IntakeModel(center: center, owner: Ledger().host, focus: FakeDesk().focus, access: .init(files: { nil }, images: { nil }, board: { board }, isDenied: { false }, enable: { _ in }))
        panel = SearchPanel(center: center, sources: [IntakeSource(model)], images: SearchImages(icon: { _ in nil }, preview: { _ in nil }), mouse: mouse, target: { nil }, ask: { _ in .cancel })
        panel.layoutIfNeeded(); panel.begin(); panel.makeFirstResponder(panel.field)
    }
    isolated deinit { panel.dismiss(); board.releaseGlobally() }   // 见 `isReleasedOnMain`

    @Test func 点了别处_松手才收_监听随即撤掉() {
        #expect(mouse.listeners == 0)
        mouse.isDown = true; panel.resignKey()
        #expect(panel.isOpen && mouse.listeners == 1)
        mouse.release(); #expect(!panel.isOpen && mouse.listeners == 0)
    }
    /// 点设置窗、编辑窗口、贴图：那里的松手听不到，等下去面板就一直浮着。
    @Test func 点了自己的别的窗口_当场收() {
        mouse.isDown = true; mouse.isOverOwnWindow = true; panel.resignKey()
        #expect(!panel.isOpen && mouse.listeners == 0)
    }
    @Test func 没按着就当场收() { panel.resignKey(); #expect(!panel.isOpen && mouse.listeners == 0) }
    @Test func 按着时用热键之类收起_不留监听() {
        mouse.isDown = true; panel.resignKey(); panel.dismiss()
        #expect(mouse.listeners == 0)
        panel.begin(); mouse.release(); #expect(panel.isOpen)   // 上一次的松手不算到这一次头上
    }
    @Test func 拖进来又拖出去_在外面松手() {
        let drag = FakeDrag(board); board.clearContents(); board.setString("一段话", forType: .string)
        mouse.isDown = true; panel.resignKey()
        let old = panel.frame
        #expect(panel.draggingEntered(drag) == .copy && model.isHovering && panel.frame.height == max(old.height, IntakeLayout.hovering) && panel.frame.maxY == old.maxY)
        panel.draggingExited(drag)
        #expect(!model.isHovering && panel.frame == old && panel.isOpen && mouse.listeners == 1)
        mouse.release(); #expect(!panel.isOpen)
    }
    @Test func 只许移动的不收() {
        let drag = FakeDrag(board); drag.draggingSourceOperationMask = .move
        mouse.isDown = true; panel.resignKey()
        #expect(panel.draggingEntered(drag) == [] && panel.draggingUpdated(drag) == [] && !model.isHovering)
        mouse.release(); #expect(!panel.isOpen)
    }
    @Test func 放进来就留着_监听撤掉_再失去键盘也不收() async {
        let drag = FakeDrag(board); board.clearContents(); board.writeObjects([URL(filePath: "/不存在/没有.png") as NSURL])
        mouse.isDown = true; panel.resignKey(); _ = panel.draggingEntered(drag)
        mouse.isDown = false; mouse.release()                    // 松手的通知先到
        #expect(panel.isOpen && panel.performDragOperation(drag)); panel.draggingEnded(drag)
        #expect(panel.isOpen && mouse.listeners == 0 && model.isShowing && panel.firstResponder === panel)
        panel.resignKey(); #expect(panel.isOpen)
        #expect(await eventually { if case .failed(.unreadable("没有.png")) = model.stage { true } else { false } } && panel.frame.height == IntakeLayout.header)
    }
    /// 系统弹授权窗时面板会失去键盘。列完或失败后拿回来，否则 Esc 送不到，点别处也收不掉。
    @Test func 等文件夹第一次列出时不收_列完拿回键盘_之后照旧() {
        let source = ManualSource("文件", understandsTokens: true)
        let panel = SearchPanel(center: CommandRouter.stub(), sources: [source], images: SearchImages(icon: { _ in nil }, preview: { _ in nil }), mouse: mouse, target: { nil }, ask: { _ in .cancel })
        var regained = 0; panel.regain = { regained += 1 }   // 真拿会把面板显示出来
        panel.layoutIfNeeded(); defer { panel.dismiss() }
        for answer in [SearchBatch(items: [item("1")], isFinal: true), SearchBatch(items: [], isFinal: true, failure: .stale)] {
            regained = 0; panel.begin(); panel.model.rewrite("", [SearchToken(id: "1", source: "文件", title: "文稿", symbol: "folder", value: "at:/文稿", trail: [])])
            panel.resignKey(); #expect(panel.isOpen && regained == 0)
            source.update.last!(SearchBatch(items: [], isFinal: false)); #expect(regained == 0)
            source.update.last!(answer); #expect(regained == 1)
            panel.model.type("词"); source.update.last!(answer); #expect(regained == 1)              // 只拿一次
            panel.resignKey(); #expect(!panel.isOpen)                                                // 恢复原规则
        }
        // 写着的字与光标不动：全选了的话，接着打的字会把它换掉。
        panel.begin(); panel.makeFirstResponder(panel.field); let editor = panel.field.currentEditor() as? NSTextView
        panel.model.rewrite("报价", [SearchToken(id: "1", source: "文件", title: "文稿", symbol: "folder", value: "at:/文稿", trail: [])]); editor?.setSelectedRange(NSRange(location: 1, length: 0))
        panel.resignKey(); source.update.last!(.finished([item("1")])); #expect(regained == 2 && editor?.selectedRange() == NSRange(location: 1, length: 0))
        editor?.insertText("单", replacementRange: NSRange(location: NSNotFound, length: 0)); #expect(panel.field.stringValue == "报单价" && panel.model.query == "报单价"); panel.dismiss()
        // 没失去过键盘的不去拿；等的时候收起了也不拿。
        panel.begin(); panel.model.type("词"); panel.model.rewrite("", [SearchToken(id: "1", source: "文件", title: "文稿", symbol: "folder", value: "at:/文稿", trail: [])])
        source.update.last!(.finished([])); #expect(regained == 2)
        panel.model.rewrite("", [SearchToken(id: "2", source: "文件", title: "桌面", symbol: "folder", value: "at:/桌面", trail: [])])
        panel.resignKey(); #expect(panel.isOpen); panel.dismiss(); source.update.last!(.finished([])); #expect(!panel.isOpen && regained == 2)
    }
}

/// 拖动会话的替身：只有那块内容与来源许可的做法。
@MainActor final class FakeDrag: NSObject, @MainActor NSDraggingInfo {
    let draggingPasteboard: NSPasteboard
    var draggingSourceOperationMask: NSDragOperation = [.copy, .move]
    init(_ board: NSPasteboard) { draggingPasteboard = board }
    let draggingDestinationWindow: NSWindow? = nil, draggingLocation = NSPoint.zero, draggedImageLocation = NSPoint.zero, draggedImage: NSImage? = nil
    var draggingSource: Any?
    let draggingSequenceNumber = 1, springLoadingHighlight = NSSpringLoadingHighlight.none
    var draggingFormation = NSDraggingFormation.default, animatesToDestination = false, numberOfValidItemsForDrop = 1
    func slideDraggedImage(to screenPoint: NSPoint) {}
    func enumerateDraggingItems(options: NSDraggingItemEnumerationOptions, for view: NSView?, classes: [AnyClass], searchOptions: [NSPasteboard.ReadingOptionKey: Any], using block: @escaping (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void) {}
    func resetSpringLoading() {}
}
