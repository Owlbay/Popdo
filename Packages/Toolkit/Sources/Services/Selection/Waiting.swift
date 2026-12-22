import Foundation

/// 等一件事，但随时可以不等。Task 取消或 `wake()` 都会让等待的一方醒来重新核对，
/// 所以系统采集卡住时，取消、锁屏、停用仍立即生效，迟到的结果丢弃。
@MainActor final class Waiting {
    private var sleepers: [UUID: CheckedContinuation<Void, Never>] = [:]

    func wake() {
        let all = sleepers.values
        sleepers = [:]
        all.forEach { $0.resume() }
    }
    /// 睡到下一次 `wake()` 或 Task 取消。醒来不代表条件成立，调用方自己在循环里核对。
    func pause() async {
        let id = UUID()
        await withTaskCancellationHandler {
            if Task.isCancelled { return }
            await withCheckedContinuation { sleepers[id] = $0 }
        } onCancel: { Task { @MainActor in self.sleepers.removeValue(forKey: id)?.resume() } }
    }
    /// 返回 nil 表示不必再等了，原因由调用方判断。
    func value<Value: Sendable>(while isWanted: () -> Bool, of work: @escaping @MainActor () async -> Value) async -> Value? {
        let box = Box<Value>()
        let task = Task { box.value = await work(); wake() }
        while box.value == nil, isWanted(), !Task.isCancelled { await pause() }
        if box.value == nil { task.cancel() }
        return isWanted() && !Task.isCancelled ? box.value : nil
    }
    private final class Box<Value> { var value: Value? }
}
