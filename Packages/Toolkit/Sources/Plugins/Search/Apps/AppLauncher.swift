import AppKit
import Contracts

/// 系统里与打开、退出应用有关的几件事。只有应用搜索用，所以不进框架。
@MainActor public protocol Workspace: AnyObject {
    /// 这个包标识正在运行的每一份，各自从哪里启动的（真实路径）。
    func running(_ bundleID: String) -> [String]
    /// 正在运行的全部应用，各自从哪里启动的（真实路径）。
    func runningApps() -> Set<String>
    /// 藏起从这条路径启动的那一份；别处的同一应用不动。系统没接受时返回 false。
    func hide(_ path: String) -> Bool
    /// 请那一份退出，不等它退完：它可能还在问要不要保存。系统没接受时返回 false。
    func quit(_ path: String, force: Bool) -> Bool
    /// 打开**这条路径**上的应用；它已经在跑就带到前面，不拿别处在跑的同一应用顶替。
    /// - Parameter newInstance: 不理会已经在跑的，另起一份。
    func open(_ app: URL, newInstance: Bool) async throws(ActionError)
}
extension Capability where Service == any Workspace { public static var appWorkspace: Self { Self("search.workspace") } }

@MainActor enum AppLauncher {
    /// 打开或激活所选的那一份（APP-04）。只有别处在跑、它自己没在跑时才另起；它已经在跑就绝不再开一个。
    static func open(_ app: InstalledApp, with workspace: any Workspace) async throws(ActionError) {
        let copies = app.info.bundleID.map(workspace.running) ?? []
        // 给真实路径：系统按启动位置认在跑的那一份，列出来的可能是链接。
        try await workspace.open(URL(filePath: app.real), newInstance: !copies.isEmpty && !copies.contains(app.real))
    }
}

public final class SystemWorkspace: Workspace {
    public init() {}
    public func running(_ bundleID: String) -> [String] {
        NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).compactMap { $0.bundleURL.map { SystemAppFolders.real($0.path) } }
    }
    public func runningApps() -> Set<String> {
        Set(NSWorkspace.shared.runningApplications.compactMap { $0.bundleURL.map { SystemAppFolders.real($0.path) } })
    }
    public func hide(_ path: String) -> Bool { ask(path) { $0.hide() } }
    public func quit(_ path: String, force: Bool) -> Bool { ask(path) { force ? $0.forceTerminate() : $0.terminate() } }
    /// 同一路径开着几个进程时都要请到。
    private func ask(_ path: String, _ request: (NSRunningApplication) -> Bool) -> Bool {
        let found = NSWorkspace.shared.runningApplications.filter { $0.bundleURL.map { SystemAppFolders.real($0.path) } == path }
        return !found.map(request).contains(false) && !found.isEmpty
    }
    /// 已经在跑的也走「打开」，不用 `NSRunningApplication.activate()`：搜索面板不激活本应用，那只是个请求，后台发出的系统可以不理会，
    /// 而且窗口全关掉的应用要靠「打开」重新开出窗口。
    static func options(newInstance: Bool) -> NSWorkspace.OpenConfiguration {
        let options = NSWorkspace.OpenConfiguration()
        options.createsNewApplicationInstance = newInstance
        options.allowsRunningApplicationSubstitution = false
        return options
    }
    public func open(_ app: URL, newInstance: Bool) async throws(ActionError) {
        do { _ = try await NSWorkspace.shared.openApplication(at: app, configuration: Self.options(newInstance: newInstance)) } catch {
            throw .failed(.file, error.localizedDescription)
        }
    }
}
