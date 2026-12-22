import AppKit

/// 保证只有一份在运行（HST-01）。第二份会再建一套菜单与热键，还会和第一份互相覆盖偏好。
/// 用文件锁而不查进程表：两份同时启动时也恰好留下一份，进程退出（含崩溃）由系统自动放开。
struct InstanceLock: ~Copyable {
    private let descriptor: Int32
    /// 已被占用时返回 nil。其他错误（目录不可写）当作没有占用，不因此拦住启动。
    init?(at url: URL) {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        descriptor = open(url.path, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
        if descriptor >= 0, flock(descriptor, LOCK_EX | LOCK_NB) != 0, errno == EWOULDBLOCK { close(descriptor); return nil }
    }
    deinit { if descriptor >= 0 { close(descriptor) } }

    static var defaultURL: URL { .applicationSupportDirectory.appending(path: "local.mactoolkit.app/instance.lock") }
    /// 把已在运行的那一份带到前面。
    @MainActor static func activateOther() {
        let mine = ProcessInfo.processInfo.processIdentifier
        NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? "")
            .first { $0.processIdentifier != mine }?.activate()
    }
}
