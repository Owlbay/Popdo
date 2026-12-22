import AppKit
import Contracts
import Selection

/// 选区替身：测试扮演用户，框选、回车、Esc、点按钮，或让窗口关闭、断屏。
@MainActor public final class FakeSelection: SelectionService, SelectionSession {
    public var owner: Owner?
    public var nextError: ActionError?
    public let changes = ChangeSignal()
    public private(set) var options: SelectionOptions?
    public private(set) var toolbar: NSStackView?
    public private(set) var isOpen = false
    /// 正在让开（保存面板、实时预览）。
    public private(set) var isAside = false
    public private(set) var target: ScreenTarget?
    public static let display = ScreenTarget.Display(id: 1, uuid: "TEST", pixelWidth: 200, pixelHeight: 100, scale: 2)
    public static let region = ScreenTarget.region(CGRect(x: 0, y: 0, width: 120, height: 80), on: display)
    private var waiter: CheckedContinuation<Result<ScreenTarget, ActionError>, Never>?
    private var pending: Result<ScreenTarget, ActionError>?
    private var isLost = false
    public init() {}

    public func begin(_ options: SelectionOptions) async throws(ActionError) -> any SelectionSession {
        if let error = nextError { nextError = nil; throw error }
        self.options = options; isOpen = true; isAside = false; isLost = false; pending = nil; target = nil
        return self
    }
    public func attach(_ toolbar: NSView) { self.toolbar = toolbar as? NSStackView }
    public func confirmed() async throws(ActionError) -> ScreenTarget {
        if isLost { throw .stale }
        if let pending { self.pending = nil; return try pending.get() }
        return try await withTaskCancellationHandler {
            await withCheckedContinuation { waiter = $0 }
        } onCancel: { Task { @MainActor in self.end(.failure(.cancelled)) } }.get()
    }
    public func confirm() { if let target { end(.success(target)) } }
    public func image() async throws(ActionError) -> ImageRef {
        guard case .region(let rect, let display) = target, let owner else { throw .stale }
        return try ImageRef(copying: TestImage.make(), crop: rect, scale: display.scale, owner: owner)
    }
    public func stepAside() -> @MainActor () -> Void {
        isAside = true
        return { self.isAside = false }
    }
    public func close() { isOpen = false; isAside = false; toolbar = nil; target = nil; end(.failure(.cancelled)) }
    private func end(_ result: Result<ScreenTarget, ActionError>) {
        if let waiter { self.waiter = nil; waiter.resume(returning: result) } else if isOpen { pending = result }
    }
    private func move(to new: ScreenTarget?) { target = new; changes.send() }
    // 用户动作
    public func select(_ target: ScreenTarget = FakeSelection.region) { move(to: target) }
    public func pressReturn() { confirm() }
    public func pressEscape() { end(.failure(.cancelled)) }
    /// 目标窗口关闭：回到选择，继续等。
    public func closeWindow() { move(to: nil) }
    /// 断屏、锁屏：本次选区结束。
    public func loseDisplay() { isLost = true; move(to: nil); end(.failure(.stale)) }
    public var buttons: [String] { toolbar?.arrangedSubviews.compactMap { $0.identifier?.rawValue } ?? [] }
    public func click(_ id: String) {
        toolbar?.arrangedSubviews.compactMap { $0 as? NSButton }.first { $0.identifier?.rawValue == id }?.performClick(nil)
    }
}
