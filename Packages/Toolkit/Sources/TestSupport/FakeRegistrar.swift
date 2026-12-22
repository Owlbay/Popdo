import Contracts
import Hotkeys

@MainActor public final class FakeRegistrar: HotkeyRegistrar {
    public private(set) var handlers: [KeyCombo: @MainActor (Bool) -> Void] = [:]
    public var reserved: Set<KeyCombo> = [], occupied: Set<KeyCombo> = []
    /// 尝试注册的次数，含被拒绝的。
    public private(set) var attempts = 0
    /// 同时注册着的最少个数，用来看改绑中途有没有把旧键先放掉。
    public private(set) var fewest = 0
    public func resetFewest() { fewest = handlers.count }
    public init() {}
    public func register(_ combo: KeyCombo, handler: @escaping @MainActor (Bool) -> Void) throws(HotkeyRejection) {
        attempts += 1
        if occupied.contains(combo) || handlers[combo] != nil { throw .occupied }
        handlers[combo] = handler
    }
    public func unregister(_ combo: KeyCombo) { handlers[combo] = nil; fewest = min(fewest, handlers.count) }
    public func press(_ combo: KeyCombo) { handlers[combo]?(true) }
    public func release(_ combo: KeyCombo) { handlers[combo]?(false) }
}
