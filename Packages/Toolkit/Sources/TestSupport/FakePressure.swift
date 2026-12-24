import Contracts
import Foundation
import Synchronization

/// 由测试决定紧不紧张、磁盘还剩多少。
@MainActor public final class FakePressure: PressureSource {
    private let signal = ChangeSignal()
    private let free = Mutex<Int64?>(.max), purgeable = Mutex<Int64>(0)
    public private(set) var tight: Set<Pressure> = []
    /// 当前订阅数。没有后台工作和缓存时应为 0。
    public private(set) var observerCount = 0
    public init() {}
    public func observe(_ body: @escaping @MainActor () -> Void) -> Subscription {
        let inner = signal.observe(body)
        observerCount += 1
        return Subscription { [weak self] in inner.cancel(); self?.observerCount -= 1 }
    }
    /// 没人订阅时也能改，正好模拟监听之前就已经紧张。
    public func set(_ tight: Set<Pressure>) { self.tight = tight; signal.send() }
    /// 不发通知；要通知时再调用 `nudge()`。nil 表示查不到。
    public nonisolated func setFree(_ bytes: Int64?, purgeable extra: Int64 = 0) { free.withLock { $0 = bytes }; purgeable.withLock { $0 = extra } }
    public func nudge() { signal.send() }
    public nonisolated func freeSpace(at folder: URL, purgeable: Bool) -> Int64? {
        free.withLock { $0 }.map { purgeable ? $0 + self.purgeable.withLock { $0 } : $0 }
    }
    /// 只看路径：/Volumes 下每个名字一个卷，其余同在系统盘。
    public nonisolated func volume(of folder: URL) -> String? {
        let parts = folder.pathComponents
        return parts.count > 2 && parts[1] == "Volumes" ? parts[2] : "/"
    }
}
