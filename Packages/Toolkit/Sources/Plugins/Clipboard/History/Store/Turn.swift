import Foundation

/// 同一个目录一次只许一处开库或清空。SQLite 的锁只管库里的数据，管不到旁边的图片，也拦不住库文件整个被删掉。
/// 设置区从开库占到关库；组件只在开始用库时占一下，之后别处看到 `isReady` 就转给它。
@MainActor enum Turn {
    /// 有这一项就是有人占着，里面是排队的。
    private static var queues: [String: [CheckedContinuation<Void, Never>]] = [:]

    static func take(_ folder: URL) async {
        if queues[folder.path] == nil { queues[folder.path] = [] } else { await withCheckedContinuation { queues[folder.path]?.append($0) } }
    }
    /// 后面有没有人在等。跨批的清理每批之后看一眼，有就让。
    static func isAwaited(_ folder: URL) -> Bool { queues[folder.path]?.isEmpty == false }
    /// 直接交给下一个，中间没有空档。
    static func pass(_ folder: URL) {
        guard let queue = queues[folder.path] else { return }
        if let next = queue.first { queues[folder.path]?.removeFirst(); next.resume() } else { queues[folder.path] = nil }
    }
}
