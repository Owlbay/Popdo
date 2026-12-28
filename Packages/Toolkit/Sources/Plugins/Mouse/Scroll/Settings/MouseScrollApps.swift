import AppKit
import Contracts

/// 设置页认应用、看应用开关要用的几样。测试换成自己的。
@MainActor struct MouseScrollApps {
    /// 本应用的标识，它自己不能加进名单。
    var own: String?
    /// 选中的 `.app` 是哪个应用；认不出来是 nil。
    var identity: (URL) -> ExcludedApp?
    /// 名单里的这一个现在叫什么、什么图标；已经删掉的是 nil。
    var installed: (ExcludedApp) -> (name: String, icon: NSImage)?
    /// 有应用打开或退出就叫一声，凭据结束就不再看。
    var follow: (@escaping @MainActor () -> Void) -> Subscription
    /// 应用刚打开时多半还没开始拦滚轮，隔这么久再读一次。
    var settling = Duration.seconds(2)

    /// 没有标识的按可执行文件的路径认，与滚动事件服务认目标应用是同一个口径。
    static var system: Self {
        Self(own: Bundle.main.bundleIdentifier, identity: { url in
            let bundle = Bundle(url: url)
            if let id = bundle?.bundleIdentifier { return ExcludedApp(bundleID: id, name: name(of: url)) }
            return bundle?.executableURL.map { ExcludedApp(path: $0.path, name: name(of: url)) }
        }, installed: { app in
            let found: URL?
            if let id = app.bundleID {
                found = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id)
            } else {
                // 存的是包里的可执行文件，名称和图标看外面那个应用。
                found = app.path.flatMap { FileManager.default.fileExists(atPath: $0) ? sequence(first: URL(filePath: $0)) { $0.path == "/" ? nil : $0.deletingLastPathComponent() }.first { $0.pathExtension == "app" } ?? URL(filePath: $0) : nil }
            }
            return found.map { (name(of: $0), NSWorkspace.shared.icon(forFile: $0.path)) }
        }, follow: { change in
            // 看名单本身，不靠通知：菜单栏类的应用不一定发。
            let watch = NSWorkspace.shared.observe(\.runningApplications) { _, _ in MainActor.assumeIsolated { change() } }
            return Subscription { watch.invalidate() }
        })
    }
    private static func name(of url: URL) -> String {
        let name = FileManager.default.displayName(atPath: url.path)
        return name.hasSuffix(".app") ? String(name.dropLast(4)) : name
    }
}
