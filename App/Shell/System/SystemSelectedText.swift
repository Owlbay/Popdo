import Contracts
import Foundation

/// 取词：先问辅助功能，读不到再借剪贴板模拟一次 ⌘C，读完还原。
/// 失败一律当作没选中。读到的文字只交给调用方，不留、不写日志。
@MainActor final class SystemSelectedText: SelectedTextSource, ClipboardBorrow {
    private enum Patience {
        static let accessibility = Duration.milliseconds(250), copy = Duration.milliseconds(300), step = Duration.milliseconds(10)
        /// 存下剪贴板现有内容。内容由别的应用现给时可能很慢，等不到就当作存不下。
        static let save = Duration.milliseconds(100)
    }
    private let permissions: any PermissionAccess, probe: any SelectionProbe, board: BorrowedClipboard, clock: any Clock<Duration>
    private let ended = ChangeSignal()
    private var isReading = false, restored: Int?
    private(set) var isBorrowed = false

    init(permissions: any PermissionAccess, probe: any SelectionProbe, board: BorrowedClipboard, clock: any Clock<Duration> = ContinuousClock()) {
        self.permissions = permissions; self.probe = probe; self.board = board; self.clock = clock
    }

    func observe(_ body: @escaping @MainActor (Int?) -> Void) -> Subscription {
        ended.observe { [weak self] in if let self { body(restored) } }
    }
    private func endBorrow(restored count: Int?) { isBorrowed = false; restored = count; ended.send() }

    func read() async -> String? {
        if isReading { return nil }
        isReading = true
        defer { isReading = false }
        // 另起一个任务：调用方中途取消时照样等、照样把剪贴板还回去。
        let text = await Task { await fetch() }.value?.trimmingCharacters(in: .whitespacesAndNewlines)
        return text?.isEmpty == false ? text : nil
    }
    private func fetch() async -> String? {
        guard permissions.isGranted(.accessibility), !probe.isSecureInputOn, let front = probe.front, !front.isSelf else { return nil }
        switch await answer(within: Patience.accessibility, { [probe] in await probe.selection(in: front.pid) }) ?? .unknown {
        case .text(let text): return text
        case .nothing: return nil
        case .unknown: return await copy(from: front.pid)
        }
    }
    private func copy(from pid: pid_t) async -> String? {
        guard let saved = await answer(within: Patience.save, { [board] in await board.save() }) ?? nil,
              board.changeCount == saved.count else { return nil }
        isBorrowed = true
        probe.copy(in: pid)
        guard let copied = await arrival(after: saved.count) else { endBorrow(restored: saved.count); return nil }
        endBorrow(restored: await board.restore(saved, ifStill: copied.count))
        return copied.text
    }
    /// 等对方写进剪贴板；计数一直没变是 nil。清空就让计数加一，内容随后才写上，所以变了还要等到有东西，等到时限为止。
    private func arrival(after count: Int) async -> BorrowedClipboard.Copied? {
        let isOver = clock.countdown(Patience.copy)
        while true {
            let isLast = isOver()
            if board.changeCount != count {
                let copied = await board.copied()
                if isLast || copied.hasFiles || copied.text?.isEmpty == false { return copied }
            } else if isLast { return nil }
            try? await clock.sleep(for: Patience.step)
        }
    }
    /// 先到的算数：答案，或时限到了的 nil。迟到的答案没人听。
    private func answer<T: Sendable>(within patience: Duration, _ work: @escaping @MainActor () async -> T) async -> T? {
        let (answers, answer) = AsyncStream<T?>.makeStream()
        Task { answer.yield(await work()) }
        let timer = Task { [clock] in try? await clock.sleep(for: patience); answer.yield(nil) }
        defer { timer.cancel() }
        for await first in answers { return first }
        return nil
    }
}

extension Clock where Duration == Swift.Duration {
    /// 从现在起过没过这么久。
    fileprivate func countdown(_ duration: Duration) -> () -> Bool {
        let end = now.advanced(by: duration)
        return { now >= end }
    }
}
