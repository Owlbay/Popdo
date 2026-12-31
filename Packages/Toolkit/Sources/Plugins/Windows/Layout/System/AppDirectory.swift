import AppKit
import Contracts
import Words

struct AppIdentity: Equatable, Sendable {
    /// 没有打包的程序没有标识，也就没法排除。
    var bundleID: String?
    var name: String
}

@MainActor protocol AppDirectory {
    func identity(of process: Int32) -> AppIdentity?
    /// 前台应用；是本应用自己时为 nil。
    var front: AppIdentity? { get }
    /// 前台换了应用。换到本应用自己时不报：打开设置、搜索不算离开原来的应用。
    func onFrontChange(_ body: @escaping @MainActor (AppIdentity) -> Void) -> Subscription
    /// 正在运行的应用的标识。
    var running: Set<String> { get }
    /// 装在这台电脑上的应用的名称与图标，没装返回 nil。
    func installed(_ bundleID: String) -> (name: String, icon: NSImage)?
    /// 选中的 `.app` 是哪个应用。
    func identity(at url: URL) -> AppIdentity?
    /// 系统自带的「拖移到屏幕边缘来平铺」开着。
    var tilesByDragging: Bool { get }
}

@MainActor struct SystemApps: AppDirectory {
    private static let own = ProcessInfo.processInfo.processIdentifier
    private static func identity(_ app: NSRunningApplication) -> AppIdentity? {
        app.processIdentifier == own ? nil : AppIdentity(bundleID: app.bundleIdentifier, name: app.localizedName ?? app.bundleIdentifier ?? tr(key: .init("app.one", defaultValue: "应用", comment: "取不到名字的应用")))
    }
    func identity(of process: Int32) -> AppIdentity? { NSRunningApplication(processIdentifier: process).flatMap(Self.identity) }
    var front: AppIdentity? { NSWorkspace.shared.frontmostApplication.flatMap(Self.identity) }
    func onFrontChange(_ body: @escaping @MainActor (AppIdentity) -> Void) -> Subscription {
        let center = NSWorkspace.shared.notificationCenter
        nonisolated(unsafe) let token = center.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            MainActor.assumeIsolated { if let identity = app.flatMap(Self.identity) { body(identity) } }
        }
        return Subscription { center.removeObserver(token) }
    }
    var running: Set<String> { Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier)) }
    func installed(_ bundleID: String) -> (name: String, icon: NSImage)? {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return nil }
        return (Self.name(of: url), NSWorkspace.shared.icon(forFile: url.path))
    }
    func identity(at url: URL) -> AppIdentity? {
        Bundle(url: url)?.bundleIdentifier.map { AppIdentity(bundleID: $0, name: Self.name(of: url)) }
    }
    var tilesByDragging: Bool { Self.tiles(CFPreferencesCopyAppValue("EnableTilingByEdgeDrag" as CFString, "com.apple.WindowManager" as CFString)) }
    /// 用户没动过这个开关就没有存值，而系统默认开着。
    static func tiles(_ stored: Any?) -> Bool { stored as? Bool ?? true }
    private static func name(of url: URL) -> String {
        let name = FileManager.default.displayName(atPath: url.path)
        return name.hasSuffix(".app") ? String(name.dropLast(4)) : name
    }
}

/// 组件、设置页与开启前确认接触系统的全部东西，合成一把钥匙。测试登记替身，走全程也碰不到真实窗口。
@MainActor public struct LayoutEnvironment {
    var windows: any WindowSystem, displays: any DisplayProvider, apps: any AppDirectory
    var pointer: any PointerEvents, preview: any PreviewPresenting
    var panel: @MainActor (PanelModel) -> any PanelSurface
    var ownProcess = ProcessInfo.processInfo.processIdentifier
    var wait: @MainActor (Duration) async -> Void = { try? await Task.sleep(for: $0) }
    /// 测试默认即时落位。正式环境在每次动作开始时读取系统偏好。
    var allowsMotion: @MainActor () -> Bool = { false }
    public static var system: Self { Self(windows: AXWindowSystem(), displays: SystemDisplays(), apps: SystemApps(), pointer: SystemPointer(), preview: PreviewPresenter(), panel: { LayoutPanel($0) },
                                         allowsMotion: { !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }) }
}
extension Capability where Service == LayoutEnvironment { public static var layoutEnvironment: Self { Self("windows.layout.environment") } }
