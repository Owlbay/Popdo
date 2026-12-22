import AppKit
import CapabilityAccess
import CommandRouting
import Contracts
@testable import MacToolkit
import Testing

@MainActor final class RecordingShell: Shell {
    private(set) var calls: [String] = [] { didSet { onCall() } }
    var onCall: () -> Void = {}
    func openSearch() { calls.append("search") }
    func openSettings() { calls.append("settings") }
    func openPlugins() { calls.append("plugins") }
    func quit() { calls.append("quit") }
}
@MainActor final class NoPermissions: PermissionAccess {
    private(set) var asked = 0, opened: [Permission] = []
    /// 用户在系统设置里打开的；默认一项都没有。
    var granted: Set<Permission> = []
    func isGranted(_ permission: Permission) -> Bool { granted.contains(permission) }
    func request(_ permission: Permission, reason: String) async -> Bool { asked += 1; return false }
    func openSettings(_ permission: Permission) { opened.append(permission) }
}
/// 结果由测试决定何时、以什么次序送达的来源。
@MainActor final class ManualSource: SearchSource {
    let id: String, title: String
    private(set) var asked: [String] = []
    private(set) var update: [(SearchOutcome) -> Void] = []
    /// 每次查询交出的任务，只等着被取消。
    private(set) var tasks: [Task<Void, Never>] = []
    init(_ id: String) { self.id = id; title = id }
    func search(_ query: String, update: @escaping @MainActor (SearchOutcome) -> Void) -> Task<Void, Never>? {
        asked.append(query); self.update.append(update)
        let task = Task { _ = try? await Task.sleep(for: .seconds(60)) }
        tasks.append(task)
        return task
    }
}
/// 假的前台状态：两个别的应用只当作身份使用，不会真的激活它们。
@MainActor final class FakeDesk {
    let a: NSRunningApplication, b: NSRunningApplication
    var front: NSRunningApplication?, isActive = true
    private(set) var given: [NSRunningApplication] = []
    private let center = NotificationCenter()
    /// 取消后路由立即返回，说明窗随后才收起，因此替身可能先没了。
    private(set) lazy var focus = FocusKeeper(front: { [weak self] in self?.front }, isActive: { [weak self] in self?.isActive ?? false },
                                              give: { [weak self] in self?.given.append($0) }, notifications: center)
    init() {
        let others = NSWorkspace.shared.runningApplications.filter { $0 != .current && !$0.isTerminated }
        a = others[0]; b = others[1]; front = a
    }
    /// 用户切到某个应用。
    func activate(_ app: NSRunningApplication) {
        front = app; isActive = app == .current
        center.post(name: NSWorkspace.didActivateApplicationNotification, object: nil, userInfo: [NSWorkspace.applicationUserInfoKey: app])
    }
}
@MainActor func item(_ id: String, run: @escaping @MainActor () -> Void = {}) -> SearchItem {
    SearchItem(id: id, title: "标题\(id)", symbol: "doc", origin: "测试", actions: [
        .init(id: "open", title: "打开", symbol: "return", run: run), .init(id: "copy", title: "拷贝路径", symbol: "doc.on.doc", run: {}),
    ])
}
@MainActor func eventually(_ condition: () -> Bool) async -> Bool {
    for _ in 0..<3000 { if condition() { return true }; try? await Task.sleep(for: .milliseconds(1)) }
    return condition()
}
/// 真实按键事件，走 NSApplication 的分发，与用户按键同一条路径。
@MainActor func press(_ keyCode: UInt16, _ characters: String, _ modifiers: NSEvent.ModifierFlags = [], in window: NSWindow) {
    for type in [NSEvent.EventType.keyDown, .keyUp] {
        NSApp.sendEvent(NSEvent.keyEvent(with: type, location: .zero, modifierFlags: modifiers, timestamp: ProcessInfo.processInfo.systemUptime,
                                         windowNumber: window.windowNumber, context: nil, characters: characters,
                                         charactersIgnoringModifiers: characters, isARepeat: false, keyCode: keyCode)!)
    }
}
extension UserDefaults {
    fileprivate static let testFolder = temporaryFolder()
    /// 每次都是一份全新的偏好，绝不碰用户自己的。存成临时目录里独有的文件：固定的域名会被同时跑测试的另一个工作区清空；
    /// 域名带进程号则删不干净，cfprefsd 会把空文件写回用户的偏好目录。用它的套件都带 `.ownsScreen`，由那里在每个用例后删除。
    static var fresh: UserDefaults {
        try? FileManager.default.createDirectory(at: testFolder, withIntermediateDirectories: true)
        return UserDefaults(suiteName: testFolder.appending(path: UUID().uuidString).path)!
    }
}
func temporaryFolder() -> URL {
    let url = FileManager.default.temporaryDirectory.appending(path: "MacToolkitTests-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}
/// 左上角 2×2 为绿，其余为红。
@MainActor func sampleImage(_ owner: Owner, scale: CGFloat = 2) throws -> ImageRef {
    try ImageRef(width: 8, height: 6, scale: scale, owner: owner) { context in
        context.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)); context.fill(CGRect(x: 0, y: 0, width: 8, height: 6))
        context.setFillColor(CGColor(srgbRed: 0, green: 1, blue: 0, alpha: 1)); context.fill(CGRect(x: 0, y: 0, width: 2, height: 2))
    }
}
/// 返回 RGBA，(0,0) 为左上角。
func pixel(_ image: CGImage, _ x: Int, _ y: Int) -> [UInt8] {
    var out = [UInt8](repeating: 0, count: 4)
    out.withUnsafeMutableBytes { raw in
        let context = CGContext(data: raw.baseAddress, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.draw(image, in: CGRect(x: -x, y: y + 1 - image.height, width: image.width, height: image.height))
    }
    return out
}
/// 插件运行时的替身：给什么组件就启用什么。包外造不出组件身份，一律借用宿主的。
@MainActor final class StubRuntime: ComponentHost {
    let changes = ChangeSignal()
    private let types: [ComponentID: any Component.Type], capabilities: CapabilityRegistry, ledger: Ledger
    private var live: [ComponentID: any Component] = [:]
    init(_ types: [any Component.Type], capabilities: CapabilityRegistry, ledger: Ledger) {
        self.types = Dictionary(uniqueKeysWithValues: types.map { ($0.manifest.id, $0) }); self.capabilities = capabilities; self.ledger = ledger
    }
    func admission(of component: ComponentID) -> ActionError? { types[component] == nil ? .disabled(component) : nil }
    func liveInstance(of component: ComponentID) -> (any Component)? { live[component] }
    func activate(_ component: ComponentID) throws(ActionError) -> (any Component, Owner) {
        if let reason = admission(of: component) { throw reason }
        if let instance = live[component] { return (instance, ledger.host) }
        let made = try types[component]!.init(context: capabilities.context(for: ledger.host, manifest: types[component]!.manifest))
        live[component] = made
        return (made, ledger.host)
    }
}
extension CommandRouter {
    /// 真实路由加替身运行时，只含给出的组件。
    static func stub(_ types: any Component.Type..., permissions: any PermissionAccess = NoPermissions()) -> CommandRouter {
        let capabilities = CapabilityRegistry()
        return CommandRouter(catalog: Catalog(host: HostComponent.manifest, plugins: [PluginManifest(id: "test", title: "测试", components: types.map { $0.manifest })]),
                             capabilities: capabilities, host: StubRuntime(types, capabilities: capabilities, ledger: Ledger()),
                             permissions: permissions, isTargetCurrent: { _ in false })
    }
}
/// 正挂在别的窗口上的提示窗，按文字认出自己的那个。
@MainActor func sheets(_ text: String) -> [NSWindow] {
    func contains(_ view: NSView) -> Bool { (view as? NSTextField)?.stringValue.contains(text) == true || view.subviews.contains(where: contains) }
    return NSApp.windows.filter { $0.isVisible && $0.sheetParent != nil && $0.contentView.map(contains) == true }
}
/// 直接点提示窗里的按钮。不需要键盘焦点，用户正在用别的应用时也能跑完。
@MainActor func click(_ button: String, in text: String) async throws {
    func find(_ view: NSView) -> NSButton? { (view as? NSButton).flatMap { $0.title == button ? $0 : nil } ?? view.subviews.lazy.compactMap(find).first }
    #expect(await eventually { !sheets(text).isEmpty })
    try #require(sheets(text).first?.contentView.flatMap(find)).performClick(nil)
    #expect(await eventually { sheets(text).isEmpty })
}
/// 测试进程由 xcodebuild 在后台启动，不强制激活就拿不到键盘焦点，按键也就到不了提示窗。
@MainActor func answer(_ text: String, _ keyCode: UInt16, _ characters: String) async throws {
    NSApp.activate(ignoringOtherApps: true)
    #expect(await eventually { sheets(text).first?.isKeyWindow == true })
    press(keyCode, characters, in: try #require(sheets(text).first))
    #expect(await eventually { sheets(text).isEmpty })
}
/// 会开窗口的套件逐个跑。它们共用同一个 NSApp：别的套件开着的窗口会让「还有没有窗口在用」的判断出错，也会抢走键盘焦点。
struct OwnsScreen: SuiteTrait, TestScoping {
    @MainActor private static var isBusy = false, waiting: [CheckedContinuation<Void, Never>] = []
    @MainActor private static func enter() async {
        if isBusy { await withCheckedContinuation { waiting.append($0) } } else { isBusy = true }
    }
    @MainActor private static func leave() { if waiting.isEmpty { isBusy = false } else { waiting.removeFirst().resume() } }
    func provideScope(for test: Test, testCase: Test.Case?, performing function: @Sendable () async throws -> Void) async throws {
        await Self.enter()
        let result: Result<Void, any Error>
        do { result = .success(try await function()) } catch { result = .failure(error) }
        try? FileManager.default.removeItem(at: UserDefaults.testFolder)
        await Self.leave()
        try result.get()
    }
}
extension Trait where Self == OwnsScreen { static var ownsScreen: Self { Self() } }
