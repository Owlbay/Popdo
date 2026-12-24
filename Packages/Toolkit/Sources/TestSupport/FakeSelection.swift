import AppKit
import Contracts
import Selection

/// 选区替身：测试扮演用户，框选、回车、Esc、点按钮，或让窗口关闭、断屏。附属卡与正式实现共用 `AccessoryDock`，规矩一致。
@MainActor public final class FakeSelection: SelectionService, SelectionSession {
    public var owner: Owner?
    public var nextError: ActionError?
    /// 取图时抛出，模拟窗口采集失败。
    public var imageError: ActionError?
    /// 开始过几次。延时重截会再开始一次。
    public private(set) var begun = 0
    public let changes = ChangeSignal()
    public private(set) var options: SelectionOptions?
    public private(set) var toolbar: NSView?
    public private(set) var isOpen = false
    /// 正在让开（保存面板、实时预览）。
    public var isAside: Bool { asides > 0 }
    /// 用户正按着鼠标拖。测试自己拨。
    public var isDragging = false
    /// 让开之后重新显示过几次。
    public private(set) var reveals = 0
    /// 选区层上写过的话，依次。让开期间与收场之后写不出来，与正式实现一致。
    public private(set) var notices: [String] = []
    private var asides = 0
    public private(set) var target: ScreenTarget?
    public static let display = ScreenTarget.Display(id: 1, uuid: "TEST", pixelWidth: 200, pixelHeight: 100, scale: 2)
    public static let region = ScreenTarget.region(CGRect(x: 0, y: 0, width: 120, height: 80), on: display)
    private var waiter: CheckedContinuation<Result<ScreenTarget, ActionError>, Never>?
    private var pending: Result<ScreenTarget, ActionError>?
    private var isLost = false
    private var dock = AccessoryDock { _ in }
    public init() { dock.close() }
    /// 能力 `.selectionAccessory` 的门面。
    public func accessories(for owner: Owner) -> any SelectionAccessories { Accessories(selection: self, owner: owner) }
    private final class Accessories: SelectionAccessories {
        let selection: FakeSelection, owner: Owner
        init(selection: FakeSelection, owner: Owner) { self.selection = selection; self.owner = owner }
        func attach(_ card: NSView, for call: Invocation, primary: (@MainActor () -> Void)?) throws(ActionError) -> any AccessorySlot {
            try owner.checkActive()
            return try selection.dock.attach(card, for: call, owner: owner, primary: primary)
        }
    }
    public var version: ContentVersion { dock.version }
    public var accessory: ActionID? { dock.action }
    /// 挂着的附属卡。
    public var card: NSView? { dock.card }
    public func dismissAccessory() { dock.dismiss() }

    public func begin(_ options: SelectionOptions) async throws(ActionError) -> any SelectionSession {
        if let error = nextError { nextError = nil; throw error }
        begun += 1; self.options = options; isOpen = true; asides = 0; isLost = false; pending = nil; target = nil
        dock.close(); dock = AccessoryDock { _ in }; dock.session = self
        return self
    }
    public func attach(_ toolbar: NSView) { self.toolbar = toolbar }
    public func confirmed() async throws(ActionError) -> ScreenTarget {
        if isLost { throw .stale }
        if let pending { self.pending = nil; return try pending.get() }
        return try await withTaskCancellationHandler {
            await withCheckedContinuation { waiter = $0 }
        } onCancel: { Task { @MainActor in self.end(.failure(.cancelled)) } }.get()
    }
    public func confirm() { if let target { end(.success(target)) } }
    public func image() async throws(ActionError) -> ImageRef {
        if let imageError { throw imageError }
        guard case .region(let rect, let display) = target, let owner else { throw .stale }
        return try ImageRef(copying: TestImage.make(), crop: rect, scale: display.scale, owner: owner)
    }
    public func stepAside() -> @MainActor () -> Void {
        asides += 1
        var isDone = false
        return {
            if isDone || !self.isOpen { return }
            isDone = true
            self.asides -= 1
            if !self.isAside { self.reveals += 1 }
        }
    }
    public func notify(_ text: String) -> Bool {
        guard isOpen, !isAside, !isLost else { return false }
        notices.append(text)
        return true
    }
    public func close() { isOpen = false; asides = 0; toolbar = nil; target = nil; end(.failure(.cancelled)); dock.close() }
    private func end(_ result: Result<ScreenTarget, ActionError>) {
        if let waiter { self.waiter = nil; waiter.resume(returning: result) } else if isOpen { pending = result }
    }
    private func move(to new: ScreenTarget?) {
        let isNew = new != target
        target = new
        if isNew { dock.advance() }
        changes.send()
    }
    // 用户动作
    public func select(_ target: ScreenTarget = FakeSelection.region) { move(to: target) }
    public func pressReturn() { if !dock.press() { confirm() } }
    public func pressEscape() { if accessory != nil { dock.dismiss() } else { end(.failure(.cancelled)); dock.close() } }
    /// 目标窗口关闭：回到选择，继续等。
    public func closeWindow() { move(to: nil) }
    /// 断屏、锁屏：本次选区结束。
    public func loseDisplay() { isLost = true; dock.close(); move(to: nil); end(.failure(.stale)) }
    /// 工具栏里看得见的全部入口，按摆放次序；按钮带菜单时，菜单项紧跟在它后面。
    public var buttons: [String] { entries.map(\.id) }
    public func click(_ id: String) { entries.first { $0.id == id }?.click() }
    private var entries: [(id: String, click: () -> Void)] {
        func find(_ view: NSView) -> [(id: String, click: () -> Void)] {
            if view.isHidden { return [] }
            guard let button = view as? NSButton, let id = button.identifier?.rawValue else { return ((view as? NSStackView)?.views ?? view.subviews).flatMap(find) }
            let items = (button.menu?.items ?? []).enumerated().compactMap { index, item in
                item.identifier.map { (id: $0.rawValue, click: { button.menu!.performActionForItem(at: index) }) }
            }
            return [(id, { button.performClick(nil) })] + items
        }
        return toolbar.map(find) ?? []
    }
}
