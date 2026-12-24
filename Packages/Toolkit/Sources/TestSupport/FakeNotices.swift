import Contracts

/// 结果提示替身。不计时：要模拟「约 4 秒后自己收起」就调 `expire()`。
@MainActor public final class FakeNotices {
    private struct Item { let owner: Owner, notice: Notice, onButton: (@MainActor () -> Void)?, revoked: Subscription }
    private var items: [Item] = []
    /// 弹过的全部，按先后。
    public private(set) var shown: [Notice] = []
    /// 还显示着的。
    public var visible: [Notice] { items.map(\.notice) }
    public init() {}

    /// 按最近一条带这个按钮的提示。只执行组件给的闭包，不替它收起。没有这个按钮返回 false。
    @discardableResult public func press(_ button: String) -> Bool {
        guard let item = items.last(where: { $0.notice.button == button }) else { return false }
        item.onButton?()
        return true
    }
    public func expire() { items.removeAll { !$0.notice.stays } }

    public func service(for owner: Owner) -> any Notices { Door(fake: self, owner: owner) }
    private func show(_ notice: Notice, _ owner: Owner, _ onButton: (@MainActor () -> Void)?) {
        guard owner.isActive else { return }
        if let key = notice.key { dismiss(key, owner) }
        shown.append(notice)
        items.append(Item(owner: owner, notice: notice, onButton: onButton,
                          revoked: owner.onRevoke { [weak self] in self?.items.removeAll { !$0.owner.isActive } }))
    }
    private func dismiss(_ key: String, _ owner: Owner) { items.removeAll { $0.notice.key == key && $0.owner.component == owner.component } }
    private final class Door: Notices {
        let fake: FakeNotices, owner: Owner
        init(fake: FakeNotices, owner: Owner) { self.fake = fake; self.owner = owner }
        func show(_ notice: Notice, onButton: (@MainActor () -> Void)?) { fake.show(notice, owner, onButton) }
        func dismiss(key: String) { fake.dismiss(key, owner) }
    }
}
