import Contracts

/// 设置定位替身：只记去了哪里。
@MainActor public final class FakeReveal {
    public private(set) var targets: [RevealTarget] = []
    public init() {}
    public func service(for owner: Owner) -> any Revealing { Door(fake: self, owner: owner) }
    private final class Door: Revealing {
        let fake: FakeReveal, owner: Owner
        init(fake: FakeReveal, owner: Owner) { self.fake = fake; self.owner = owner }
        func reveal(_ target: RevealTarget) { if owner.isActive { fake.targets.append(target) } }
    }
}
