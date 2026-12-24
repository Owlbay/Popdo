import Foundation
import StageCheck
import Synchronization

/// 从应用外听它的路标。只订阅本应用这一类，听不到别的应用。
final class SignpostStream: Sendable {
    private struct State { var isReady = false, partial = Data(), found: [Signpost] = [] }
    private let state = Mutex(State())
    private nonisolated(unsafe) let process = Process()

    init() throws {
        let output = Pipe()
        process.executableURL = URL(filePath: "/usr/bin/log")
        process.arguments = ["stream", "--signpost", "--style", "ndjson", "--predicate", "subsystem == \"\(Signpost.subsystem)\" AND category == \"\(Signpost.category)\""]
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        output.fileHandleForReading.readabilityHandler = { [weak self] in self?.take($0.availableData) }
        try process.run()
        // 第一行是「正在过滤」，出现了才算开始听；早于它启动应用会漏掉路标。
        let deadline = Date.now.addingTimeInterval(10)
        while !state.withLock({ $0.isReady }) {
            guard Date.now < deadline else { process.terminate(); throw StageError("听不到系统日志，要用管理员账号运行") }
            Thread.sleep(forTimeInterval: 0.05)
        }
        Thread.sleep(forTimeInterval: 1)
    }
    deinit { process.terminate() }

    private func take(_ data: Data) {
        state.withLock { state in
            state.partial.append(data)
            while let end = state.partial.firstIndex(of: 0x0A) {
                state.isReady = true
                if let mark = Signpost(line: String(decoding: state.partial[..<end], as: UTF8.self)) { state.found.append(mark) }
                state.partial.removeSubrange(...end)
            }
        }
    }
    /// 等到这个进程在 `after` 之后发出的第一个路标；超时返回 nil。
    func wait(_ name: String, _ type: String, from pid: Int32, after: UInt64, timeout: TimeInterval) -> Signpost? {
        let deadline = Date.now.addingTimeInterval(timeout)
        repeat {
            if let mark = state.withLock({ $0.found.first { $0.name == name && $0.type == type && $0.pid == pid && $0.time >= after } }) { return mark }
            Thread.sleep(forTimeInterval: 0.01)
        } while Date.now < deadline
        return nil
    }
}
