import AppKit
import Contracts
import Selection
import TranslateCommon

/// 选区里挂译文卡的地方：截图组件开的那个，或「截图翻译」自己开的。
@MainActor protocol RegionMount: AnyObject {
    /// - Parameter press: 回车。
    func attach(_ card: NSView, press: @escaping @MainActor () -> Void) throws(ActionError)
    /// 弹确认框之前选区先让开，返回恢复用的闭包。
    func stepAside() -> @MainActor () -> Void
    func closeSelection()
}

/// 截图工具栏下面的附属卡。
@MainActor final class SlotMount: RegionMount {
    private let accessories: any SelectionAccessories, call: Invocation
    private var slot: (any AccessorySlot)?, watch: Subscription?
    /// 改选、换工具、Esc、选区收起：卡已经撤了。
    var onEnd: @MainActor () -> Void = {}
    init(_ accessories: any SelectionAccessories, for call: Invocation) { self.accessories = accessories; self.call = call }

    func attach(_ card: NSView, press: @escaping @MainActor () -> Void) throws(ActionError) {
        slot = try accessories.attach(card, for: call, primary: press)
        watch = slot?.ended.observe { [weak self] in self?.onEnd() }
    }
    func stepAside() -> @MainActor () -> Void { if let slot { slot.stepAside() } else { {} } }
    func closeSelection() {
        watch = nil   // 自己收的不算「卡被撤了」
        slot?.closeSelection()
    }
}
/// 自己开的选区。回车由 `RegionFlow` 从 `confirmed()` 听到，不在这里接。
@MainActor final class SessionMount: RegionMount {
    private let session: any SelectionSession, close: @MainActor () -> Void
    init(_ session: any SelectionSession, close: @escaping @MainActor () -> Void) { self.session = session; self.close = close }
    func attach(_ card: NSView, press: @escaping @MainActor () -> Void) { session.attach(card) }
    func stepAside() -> @MainActor () -> Void { session.stepAside() }
    func closeSelection() { close() }
}

/// 卡片借给引擎的窗口位。搬进窗口之后都转给那扇窗：停在「缺语言包」的那一次翻译手里拿的仍是它，点「下载…」才接得上。
@MainActor final class RegionStage: TranslationStage {
    weak var card: NSView?
    var moved: (any TranslationStage)?
    /// 让开之后回来了。
    var onReturn: @MainActor () -> Void = {}
    private let mount: any RegionMount
    init(_ mount: any RegionMount) { self.mount = mount }

    /// 选区层让开后不在屏幕上，确认框没有窗口可贴，单独居中。
    var window: NSWindow? { moved?.window }
    func mount(_ view: NSView) -> @MainActor () -> Void {
        if let moved { return moved.mount(view) }
        card?.addSubview(view)
        return { [weak view] in view?.removeFromSuperview() }
    }
    func stepAside() -> @MainActor () -> Void {
        if let moved { return moved.stepAside() }
        let back = mount.stepAside()
        return { [weak self] in back(); self?.onReturn() }
    }
}
