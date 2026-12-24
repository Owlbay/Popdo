import AppKit
import Contracts

/// 能力 `.selectionAccessory`：把结果卡挂在别的组件开的选区里。按 Owner 各发一份门面。
/// 自己开的选区用 `SelectionSession.attach`，不走这里。
@MainActor public protocol SelectionAccessories: AnyObject {
    /// 在发起这次调用的那个选区的工具栏下方挂一张卡。
    /// 只认从选区工具栏交接来、带着版本的调用（`call.source == .selectionToolbar`、`call.version` 与当前选区同源且仍是当前）；
    /// 其余一律抛 `.stale`，所以旧选区发起的迟到调用挂不到新选区上。
    ///
    /// - 卡在的时候选区不收场，发起它的按钮点亮。同时只有一张，再挂一张就顶掉前一张。
    /// - 挂上之后截图组件不再等这次 `perform`，之后的失败由卡自己交代。
    /// - 底板与 `SelectionSession.attach` 同一条规则：卡自己或它的直接子视图里有 `FloatingPlate` 就不再垫，否则垫一块、四周留 6 点。
    ///   大小由卡的约束或固有尺寸定，变了选区层会重新摆放。Tab 能走到卡里的 `NSControl`。
    /// - Parameter primary: 卡的主按钮，回车触发它。nil（还在识别）时回车不起作用，也不会变成复制截图。
    func attach(_ card: NSView, for call: Invocation, primary: (@MainActor () -> Void)?) throws(ActionError) -> any AccessorySlot
}

/// 一张挂着的卡。卡撤掉之后，下面的方法都不起作用。
@MainActor public protocol AccessorySlot: AnyObject {
    /// 改选、换工具、Esc、选区关闭（含锁屏、断屏）、组件停用：卡已撤，接收方据此取消在途工作。
    /// 自己调用 `closeSelection()` 也会发；要带着在途工作到窗口里继续的，先放掉订阅。自己 `detach()` 不发。
    var ended: ChangeSignal { get }
    func replace(_ card: NSView, primary: (@MainActor () -> Void)?)
    /// 弹确认框前让开，返回恢复用的闭包。忘了恢复也不要紧：卡撤掉时选区自己回来。
    func stepAside() -> @MainActor () -> Void
    /// 要到窗口里继续时收掉选区，截图组件按取消收场。
    func closeSelection()
    func detach()
}

extension Capability where Service == any SelectionAccessories {
    public static var selectionAccessory: Self { Self("service.selection.accessory") }
}

/// 一次选区的内容版本，与挂在上面的那张卡。选区层与测试替身共用这一份，替身因此不会另有一套规矩。
@MainActor package final class AccessoryDock {
    package weak var session: (any SelectionSession)?
    private let source = ContentSource(), show: (NSView?) -> Void
    fileprivate private(set) var slot: Slot?

    /// - Parameter show: 把卡摆上去；nil 即撤下。
    package init(show: @escaping (NSView?) -> Void) { self.show = show }

    package var version: ContentVersion { source.current }
    package var action: ActionID? { slot?.action }
    package var card: NSView? { slot?.card }

    package func attach(_ card: NSView, for call: Invocation, owner: Owner, primary: (@MainActor () -> Void)?) throws(ActionError) -> any AccessorySlot {
        guard call.source == .selectionToolbar, let version = call.version, version.sharesSource(with: source.current), version.isCurrent else { throw .stale }
        dismiss()
        // 前一张的接收方听到 `ended` 后可能把选区收了。
        guard version.isCurrent else { throw .stale }
        let slot = Slot(self, card, call.action, primary)
        self.slot = slot
        show(card)
        slot.revoked = owner.onRevoke { [weak self, weak slot] in if let slot, self?.slot === slot { self?.dismiss() } }
        session?.changes.send()
        return slot
    }
    /// 回车。返回 true 表示卡在，这一下归它。
    package func press() -> Bool {
        guard let slot else { return false }
        slot.primary?()
        return true
    }
    /// 改选了。
    package func advance() { source.advance(); dismiss() }
    /// 选区收场。
    package func close() { source.close(); dismiss() }
    package func dismiss() {
        guard let slot else { return }
        remove(slot)
        slot.ended.send()
    }

    fileprivate func remove(_ slot: Slot) {
        self.slot = nil
        show(nil)
        slot.release()
        session?.changes.send()
    }
    fileprivate func replace(_ card: NSView) { show(card) }

    @MainActor fileprivate final class Slot: AccessorySlot {
        let ended = ChangeSignal(), action: ActionID
        private(set) var card: NSView?, primary: (@MainActor () -> Void)?
        var revoked: Subscription?
        private weak var dock: AccessoryDock?
        /// 还没恢复的让开。
        private var asides: [UUID: @MainActor () -> Void] = [:]
        init(_ dock: AccessoryDock, _ card: NSView, _ action: ActionID, _ primary: (@MainActor () -> Void)?) {
            self.dock = dock; self.card = card; self.action = action; self.primary = primary
        }
        /// 还挂着才有。
        private var home: AccessoryDock? { dock?.slot === self ? dock : nil }

        func replace(_ card: NSView, primary: (@MainActor () -> Void)?) {
            guard let home else { return }
            self.card = card; self.primary = primary
            home.replace(card)
        }
        func stepAside() -> @MainActor () -> Void {
            guard let session = home?.session else { return {} }
            let id = UUID()
            asides[id] = session.stepAside()
            return { [weak self] in self?.asides.removeValue(forKey: id)?() }
        }
        func closeSelection() { home?.session?.close() }
        func detach() { home?.remove(self) }
        /// 接收方停用时来不及恢复，不替它做的话选区就一直藏着，截图也结束不了。
        func release() {
            revoked?.cancel(); revoked = nil
            card = nil; primary = nil
            let backs = asides.values
            asides = [:]
            backs.forEach { $0() }
        }
    }
}
