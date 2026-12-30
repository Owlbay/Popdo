import AppKit
import CapabilityAccess
import CommandRouting
import Contracts
import ExternalRequests
import Hotkeys
@testable import KeyDirectory
import LoginItem
@testable import Popdo
import Providers
import ScrollEvents
import SpeechCommon
import SpeechInsert
import StillCapture
import Synchronization
import SystemKeys
import Testing
@testable import WindowsLayout
import Updates

@MainActor final class RecordingShell: Shell {
    private(set) var calls: [String] = [] { didSet { onCall() } }
    var onCall: () -> Void = {}
    func openSearch() { calls.append("search") }
    private(set) var places: [SearchToken] = []
    func openSearch(in place: SearchToken) { places.append(place); calls.append("search:\(place.title)") }
    private(set) var files: [SearchToken] = [], intakes: [FileRef] = []
    func openSearch(on file: SearchToken) { files.append(file); calls.append("file:\(file.title)") }
    func openIntake(_ file: FileRef) { intakes.append(file); calls.append("intake:\(file.url.lastPathComponent)") }
    func openSettings() { calls.append("settings") }
    func openSettings(at page: String) { calls.append("settings:\(page)") }
    func checkForUpdates() { calls.append("updates") }
    func openPlugins() { calls.append("plugins") }
    func openWelcome() { calls.append("welcome") }
    /// 给了才真的换外观。
    var appearance: AppearanceCenter?
    func appearanceMode() -> AppearanceMode { appearance?.mode ?? .system }
    func chooseAppearance(_ mode: AppearanceMode) { appearance?.choose(mode) }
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
    let descriptor: SearchSourceDescriptor
    private(set) var requests: [SearchRequest] = [], targets: [ScreenTarget?] = []
    var asked: [String] { requests.map(\.text) }
    private(set) var update: [(SearchBatch) -> Void] = []
    /// 每次查询交出的任务，只等着被取消。
    private(set) var tasks: [Task<Void, Never>] = []
    init(_ id: String, order: Int = 0, understandsTokens: Bool = false, answersBlank: Bool = false, categories: Set<SearchCategory> = []) {
        descriptor = SearchSourceDescriptor(id: id, title: id, order: order, understandsTokens: understandsTokens, categories: categories, answersBlank: answersBlank)
    }
    func search(_ request: SearchRequest, target: ScreenTarget?, update: @escaping @MainActor (SearchBatch) -> Void) -> Task<Void, Never>? {
        requests.append(request); targets.append(target); self.update.append(update)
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
    var windows: () -> [NSWindow] = { NSApp.windows }
    private let center = NotificationCenter()
    /// 取消后路由立即返回，说明窗随后才收起，因此替身可能先没了。
    private(set) lazy var focus = FocusKeeper(front: { [weak self] in self?.front }, isActive: { [weak self] in self?.isActive ?? false },
                                              give: { [weak self] in self?.given.append($0) }, windows: { [weak self] in self?.windows() ?? [] }, notifications: center)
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
/// 永远不上屏幕的窗口：是否可见、有没有键盘由测试说了算，要它到前面来只记一次。
@MainActor final class UnseenWindow: NSWindow {
    var isShown = false, hasKeyboard = false
    private(set) var fronted = 0, received: [NSEvent.EventType] = []
    init(_ content: NSView? = nil, size: CGSize = CGSize(width: 200, height: 100)) {
        super.init(contentRect: CGRect(origin: .zero, size: size), styleMask: .titled, backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        if let content { contentView = content }
    }
    override var isVisible: Bool { isShown }
    override var isKeyWindow: Bool { hasKeyboard }
    override var canBecomeMain: Bool { true }
    override func makeKeyAndOrderFront(_ sender: Any?) { fronted += 1 }
    /// 收下但不处理：右键照常分发会弹出菜单。
    override func sendEvent(_ event: NSEvent) { received.append(event.type) }
    override func order(_ place: NSWindow.OrderingMode, relativeTo other: Int) {}
    override func close() { super.close(); isShown = false }
}
/// 存着窗口的套件要用 `isolated deinit` 拆，`struct` 没有，得写成 `final class`；这里核对它管用。
/// 测试框架常在后台线程放掉套件。窗口的最后一个引用若在那里放掉，AppKit 先把它标成「正在释放」，再排到主线程去拆；
/// 其间轮到一次排版，系统就以「Cannot form weak reference」终止整个进程（已实测）。
/// - Parameter make: 造一个套件，连同它存着的窗口一起交出来。
/// - Returns: 在后台放掉以后，轮到主线程来拆之前，窗口是不是完好的。之后何时真的没了不看：同时在跑的别的套件可能正留着它。
@MainActor func isReleasedOnMain<Holder: AnyObject & Sendable>(_ make: () -> (Holder, NSWindow)) -> Bool {
    weak var window: NSWindow?
    nonisolated(unsafe) let holder = autoreleasepool {
        let (holder, kept) = make()
        window = kept
        return Unmanaged.passRetained(holder)
    }
    // 占住主线程等它放完：这时弱引用已经取不到，就是标成「正在释放」却还没拆。
    let isDone = DispatchSemaphore(value: 0)
    DispatchQueue.global().async { holder.release(); isDone.signal() }
    isDone.wait()
    return window != nil
}
extension CommandSource {
    func rows(_ query: String) -> [SearchResult] {
        var items: [SearchResult] = []
        _ = search(SearchRequest(session: UUID(), text: query), target: nil) { items = $0.items }
        return items
    }
}
extension SearchBatch {
    static func partial(_ items: [SearchResult]) -> Self { Self(items: items, isFinal: false) }
    static func finished(_ items: [SearchResult]) -> Self { Self(items: items, isFinal: true) }
    static func failed(_ error: ActionError) -> Self { Self(items: [], isFinal: true, failure: error) }
}
extension SearchResult.Action {
    init(id: String, title: String, symbol: String, key: KeyCombo? = nil, failureTitle: String? = nil, run: @escaping @MainActor @Sendable () async throws(ActionError) -> Void) {
        self.init(id: id, title: title, symbol: symbol, key: key, failureTitle: failureTitle, effect: .run(run))
    }
    @MainActor func perform() async throws(ActionError) { if case .run(let body) = effect { try await body() } }
}
@MainActor func item(_ id: String, level: Int = 0, run: @escaping @MainActor @Sendable () -> Void = {}) -> SearchResult {
    SearchResult(id: id, title: "标题\(id)", icon: .symbol("doc"), origin: "测试", level: level, actions: [
        .init(id: "open", title: "打开", symbol: "return", run: run), .init(id: "copy", title: "拷贝路径", symbol: "doc.on.doc", run: {}),
    ])
}
/// 一条偏好在磁盘上的样子，按上一版的写法拼：用现在的类型存一遍再读，看不出格式变了。
func stored(_ payload: String) -> Data { Data(#"{"version":1,"payload":"\#(Data(payload.utf8).base64EncodedString())"}"#.utf8) }
@MainActor func eventually(_ condition: () -> Bool) async -> Bool {
    for _ in 0..<3000 { if condition() { return true }; try? await Task.sleep(for: .milliseconds(1)) }
    return condition()
}
/// 用户眼里的前台。不看 `NSApp.isActive`：不激活的面板拿到键盘时它也为真（已实测），那时前台仍是别的应用。
@MainActor var isInFront: Bool { NSWorkspace.shared.frontmostApplication == .current }
/// 真实按键事件，走 NSApplication 的分发，与用户按键同一条路径。
@MainActor func press(_ keyCode: UInt16, _ characters: String, _ modifiers: NSEvent.ModifierFlags = [], in window: NSWindow) {
    for type in [NSEvent.EventType.keyDown, .keyUp] {
        NSApp.sendEvent(NSEvent.keyEvent(with: type, location: .zero, modifierFlags: modifiers, timestamp: ProcessInfo.processInfo.systemUptime,
                                         windowNumber: window.windowNumber, context: nil, characters: characters,
                                         charactersIgnoringModifiers: characters, isARepeat: false, keyCode: keyCode)!)
    }
}
/// 只记在内存里，不向系统占任何键。
@MainActor final class DeskKeys: HotkeyRegistrar {
    let reserved: Set<KeyCombo> = []
    private(set) var combos: Set<KeyCombo> = []
    func register(_ combo: KeyCombo, handler: @escaping @MainActor (Bool) -> Void) throws(HotkeyRejection) {
        guard combos.insert(combo).inserted else { throw .occupied }
    }
    func unregister(_ combo: KeyCombo) { combos.remove(combo) }
}
/// 内存里的钥匙串。
final class DeskSecrets: SecretStore {
    private let items = Mutex<[String: String]>([:])
    func read(_ id: String) async throws(ExternalError) -> Secret {
        guard let value = items.withLock({ $0[id] }) else { throw .unauthorized }
        return Secret(value)
    }
    func write(_ secret: Secret, _ id: String) async -> Bool { items.withLock { $0[id] = secret.value }; return true }
    func delete(_ id: String) async -> Bool { items.withLock { $0[id] = nil }; return true }
    func ids() async -> [String]? { items.withLock { Array($0.keys) } }
}
/// 从不联网。要联网的用例自己传替身，走到这里就是漏了。
struct NoNetwork: ExternalTransport {
    func send(_ request: URLRequest) async throws -> ExternalReply {
        Issue.record("用例没有传网络替身，却要发请求")
        throw URLError(.notConnectedToInternet)
    }
}
/// 从不下载。要下载的用例自己传替身，走到这里就是漏了。
struct NoDownloads: UpdateTransport {
    func get(_ url: URL, limit: Int, waitsForNetwork: Bool, receive: @escaping @Sendable (Data) throws -> Void) async throws {
        Issue.record("用例没有传下载替身，却要下载")
        throw URLError(.notConnectedToInternet)
    }
}
/// 一扇窗也没有，也没给授权。
struct NoWindows: WindowSystem {
    let isTrusted = false
    func onScreen() -> [WindowInfo] { [] }
    func info(_ window: ScreenTarget.Window) -> WindowInfo? { nil }
    func existing(_ windows: Set<ScreenTarget.Window>) -> Set<ScreenTarget.Window> { [] }
    func inspect(_ window: ScreenTarget.Window, timeout: Double) throws(WindowFault) -> WindowTraits { throw .untrusted }
    func place(_ window: ScreenTarget.Window, _ rect: CGRect, motion: WindowMotion?, resize: Bool, stop: @Sendable () -> Bool) throws(WindowFault) -> CGRect { throw .untrusted }
}
/// 屏幕、别的应用、鼠标、落点与面板都是空的：不监听，也不显示。
@MainActor final class NoDesktop: DisplayProvider, AppDirectory, PointerEvents, PreviewPresenting, PanelSurface {
    let pointer = CGPoint.zero, front: AppIdentity? = nil, running: Set<String> = [], tilesByDragging = false
    var closesOnResign = true
    func layout() -> DisplayLayout { DisplayLayout(displays: []) }
    func identity(of process: Int32) -> AppIdentity? { nil }
    func identity(at url: URL) -> AppIdentity? { nil }
    func installed(_ bundleID: String) -> (name: String, icon: NSImage)? { nil }
    func onFrontChange(_ body: @escaping @MainActor (AppIdentity) -> Void) -> Contracts.Subscription { Contracts.Subscription {} }
    func watch(_ kinds: Set<PointerEvent.Kind>, _ body: @escaping @MainActor (PointerEvent) -> Void) -> Contracts.Subscription { Contracts.Subscription {} }
    func show(_ rect: CGRect, below window: ScreenTarget.Window?) {}
    func hide() {}
    func place(in area: CGRect) {}
    func show() {}
    func announce(_ text: String) {}
    func close() {}
}
extension LayoutEnvironment {
    static var none: Self {
        let desktop = NoDesktop()
        return Self(windows: NoWindows(), displays: desktop, apps: desktop, pointer: desktop, preview: desktop, panel: { _ in desktop })
    }
}
/// 从不处理滚动：不建拦截器，也没有线程，状态一直是「关着」。
@MainActor final class NoScroll: ScrollEventsService {
    final class Session: ScrollSession {
        func update(_ policy: ScrollPolicy) {}
        func clear() {}
        func cancel() {}
        func finish() async -> Bool { true }
    }
    func begin(_ policy: ScrollPolicy, for owner: Owner, onChange: @escaping @MainActor (ScrollState) -> Void) throws(ActionError) -> any ScrollSession { Session() }
    func rivals() -> [String] { [] }
}
/// 认不出目标，也从不写进别的应用。要写的用例自己传替身，走到写这一步就是漏了。
@MainActor final class NoInsertion: TextInsertion {
    func capture() async -> InsertionTicket { InsertionTicket(appName: nil) }
    func check(_ ticket: InsertionTicket) async -> InsertionBlock? { .notFound }
    func insert(_ text: String, into ticket: InsertionTicket) async throws(ActionError) -> InsertionOutcome {
        Issue.record("用例没有传插入替身，却要写进别的应用")
        throw .stale
    }
    func discard(_ ticket: InsertionTicket) {}
}
/// 不去读别的应用里选中的文字。要读的用例自己传替身，走到这里就是漏了。
@MainActor final class NoSelectedText: SelectedTextSource {
    func read() async -> String? {
        Issue.record("用例没有传取词替身，却要读别的应用里选中的文字")
        return nil
    }
}
extension Composition {
    /// 没人听的外壳。装配只弱引用它，所以由这里留着。
    static let deafShell = RecordingShell()
    /// 全部用例共用的一块具名剪贴板。要看内容的用例自己传一块。
    static let deskBoard = NSPasteboard(name: .init("PopdoTests-\(UUID().uuidString)"))
    /// 测试里装配应用都走这里：只写自己关心的，没写的全是替身，不碰用户的偏好、数据、授权、焦点、全局键、钥匙串、剪贴板、网络、服务菜单、浏览器，也不看用户的窗口与鼠标，不读写别的应用里的文字。
    /// 偏好与数据的默认位置只在 `.ownsScreen` 的套件结束时清掉，别的套件传自己的临时目录。
    /// 真要核对系统那一份的用例，把正式的明写出来，如 `registrar: CarbonHotkeys()`。
    convenience init(shell: any Shell = Composition.deafShell, recovering: Bool = false, defaults: UserDefaults = .fresh,
                     dataFolder: URL = UserDefaults.testFolder.appending(path: "Data-\(UUID().uuidString)"),
                     permissions: any PermissionAccess = NoPermissions(), focus: FocusKeeper = FakeDesk().focus,
                     registrar: any HotkeyRegistrar = DeskKeys(), secrets: any SecretStore = DeskSecrets(),
                     pasteboard: NSPasteboard = Composition.deskBoard, transport: any ExternalTransport = NoNetwork(), downloads: any UpdateTransport = NoDownloads(), loginItem: (any LoginItem)? = nil, language: LanguageCenter? = nil, updates: UpdateModel? = nil,
                     openWeb: @escaping (URL) -> Bool = { _ in false },
                     isTargetCurrent: @escaping (ScreenTarget) -> Bool = ScreenTargets.isCurrent, replacesSelectedText: Bool = true,
                     registrations: [Registration] = Composition.registrations, plugins: [PluginManifest] = Composition.plugins) {
        self.init(shell: shell, recovering: recovering, defaults: defaults, dataFolder: dataFolder, permissions: permissions, focus: focus,
                  registrar: registrar, secrets: secrets, pasteboard: pasteboard, transport: transport, downloads: downloads, serviceMenu: { _ in }, openWeb: openWeb, loginItem: loginItem, language: language, updates: updates,
                  isTargetCurrent: isTargetCurrent, registrations: registrations, plugins: plugins)
        // 正式登记里就是系统那一份：开着窗口布局会监听用户的鼠标，还能移动他的窗口。要看效果的用例再换上自己的。
        if capabilities.contains(Capability.layoutEnvironment.id) { capabilities.register(.layoutEnvironment) { _ in .none } }
        // 同理：正式的那份会在系统里装上能改写滚轮的拦截器。用例在登记里已经换过的不动。
        if capabilities.service(.scrollEvents, for: ledger.host) is ScrollCenter { capabilities.register(.scrollEvents) { _ in NoScroll() } }
        // 同理：开着「插入到其他应用」就会去读用户正在用的那个输入框。用例在登记里已经换过的不动。
        if capabilities.service(.textInsertion, for: ledger.host) is SystemTextInsertion { capabilities.register(.textInsertion) { _ in NoInsertion() } }
        // 同理：从快捷键、菜单打开翻译会去读用户的前台应用，读不到时还向它发 ⌘C。
        if replacesSelectedText { capabilities.register(.selectedText) { _ in NoSelectedText() } }
    }
    /// 正式的登记表，插件只留这几个；服务与宿主自己的页面都在。要核对清单的用例用它，以后登记别的插件不必跟着改。
    static func registrations(only plugins: PluginID...) -> [Registration] { registrations.filter { $0.plugin.map(plugins.contains) ?? true } }
    /// 快捷键页改看虚构的系统快捷键，绝不读这台电脑的。其余接线就是正式登记的那一份。
    @discardableResult func useSystemKeys(_ read: @escaping @Sendable () async -> SystemKeyList = { SystemKeyList() }) -> KeyDirectoryCenter {
        let host = Registration.keyDirectoryHost(self), directory = KeyDirectoryCenter(own: host.own, recheck: host.recheck, system: read, open: { _ in })
        shortcuts.directory = directory
        return directory
    }
}
extension SearchPanel {
    /// 不看失败提示的用例用它：真要提示就是出错了，不弹窗，记成失败。
    convenience init(center: any CommandCenter, sources: [any SearchSource], modes: SearchModes = .everything, images: SearchImages = SearchImages(), target: @escaping () -> ScreenTarget? = { ScreenTargets.frontWindow() }) {
        self.init(center: center, sources: sources, modes: modes, images: images, target: target, ask: { Issue.record("不该弹提示窗：\($0.messageText)"); return .cancel })
    }
    /// 与模式无关的用例不写模式。
    convenience init(center: any CommandCenter, sources: [any SearchSource], images: SearchImages = SearchImages(), mouse: any MouseWatch = SystemMouse(),
                     target: @escaping () -> ScreenTarget? = { ScreenTargets.frontWindow() }, notices: (any Notices)? = nil, ask: @escaping PluginCenterDialogs.Ask) {
        self.init(center: center, sources: sources, modes: .everything, images: images, mouse: mouse, target: target, notices: notices, ask: ask)
    }
}
extension SearchModel {
    convenience init(center: any CommandCenter, sources: [any SearchSource], images: SearchImages = SearchImages()) { self.init(center: center, sources: sources, modes: .everything, images: images) }
}
extension SearchModes {
    /// 五个都开着，「全部」在最前：多数搜索用例看的是分组，停在「全部」才有。看默认配置的在「搜索模式」里。
    static var everything: SearchModes { of(["all", "apps", "folders", "files", "commands"]) }
    /// 开着的照这个次序，别的都关着。
    static func of(_ on: [String]) -> SearchModes {
        let modes = SearchModes(preferences: ProviderBench.Store())
        modes.change { $0 = SearchModeChoice(order: on, on: on) }
        return modes
    }
}
extension UserDefaults {
    static let testFolder = temporaryFolder()
    /// 每次都是一份全新的偏好，绝不碰用户自己的。存成临时目录里独有的文件：固定的域名会被同时跑测试的另一个工作区清空；
    /// 域名带进程号则删不干净，cfprefsd 会把空文件写回用户的偏好目录。用它的套件都带 `.ownsScreen`，由那里在每个用例后删除。
    static var fresh: UserDefaults {
        try? FileManager.default.createDirectory(at: testFolder, withIntermediateDirectories: true)
        return UserDefaults(suiteName: testFolder.appending(path: UUID().uuidString).path)!
    }
}
func temporaryFolder() -> URL {
    let url = FileManager.default.temporaryDirectory.appending(path: "PopdoTests-\(UUID().uuidString)")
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
    /// 关着的组件。改完当场通知，与真运行时一样。
    var off: Set<ComponentID> = [] { didSet { changes.send() } }
    init(_ types: [any Component.Type], capabilities: CapabilityRegistry, ledger: Ledger) {
        self.types = Dictionary(uniqueKeysWithValues: types.map { ($0.manifest.id, $0) }); self.capabilities = capabilities; self.ledger = ledger
    }
    func admission(of component: ComponentID) -> ActionError? { types[component] == nil || off.contains(component) ? .disabled(component) : nil }
    func type(of component: ComponentID) -> (any Component.Type)? { types[component] }
    func liveInstance(of component: ComponentID) -> (any Component)? { live[component] }
    func activate(_ component: ComponentID) throws(ActionError) -> (any Component, Owner) {
        if let reason = admission(of: component) { throw reason }
        if let instance = live[component] { return (instance, ledger.host) }
        let made = try types[component]!.init(context: capabilities.context(for: ledger.host, manifest: types[component]!.manifest))
        live[component] = made
        changes.send()
        return (made, ledger.host)
    }
}
extension CommandRouter {
    /// 真实路由加替身运行时，只含给出的组件。
    static func stub(_ types: any Component.Type..., permissions: any PermissionAccess = NoPermissions(), onHost: (StubRuntime) -> Void = { _ in }) -> CommandRouter {
        let capabilities = CapabilityRegistry(), host = StubRuntime(types, capabilities: capabilities, ledger: Ledger())
        onHost(host)
        return CommandRouter(catalog: Catalog(host: HostComponent.manifest, plugins: [PluginManifest(id: "test", title: "测试", components: types.map { $0.manifest })]),
                             capabilities: capabilities, host: host,
                             permissions: permissions, isTargetCurrent: { _ in false })
    }
}
/// 正挂在别的窗口上的提示窗，按文字认出自己的那个。
@MainActor func sheets(_ text: String) -> [NSWindow] {
    func contains(_ view: NSView) -> Bool { (view as? NSTextField)?.stringValue.contains(text) == true || view.subviews.contains(where: contains) }
    return NSApp.windows.filter { $0.isVisible && $0.sheetParent != nil && $0.contentView.map(contains) == true }
}
@MainActor func findButton(_ title: String, in window: NSWindow) -> NSButton? {
    func find(_ view: NSView) -> NSButton? { (view as? NSButton).flatMap { $0.title == title ? $0 : nil } ?? view.subviews.lazy.compactMap(find).first }
    return window.contentView.flatMap(find)
}
/// 直接点提示窗里的按钮。不需要键盘焦点，用户正在用别的应用时也能跑完。
@MainActor func click(_ button: String, in text: String) async throws {
    #expect(await eventually { !sheets(text).isEmpty })
    try #require(sheets(text).first.flatMap { findButton(button, in: $0) }).performClick(nil)
    #expect(await eventually { sheets(text).isEmpty })
}
/// 用按键回答提示窗。它要自己拿到键盘，这里不替它激活应用。
@MainActor func answer(_ text: String, _ keyCode: UInt16, _ characters: String) async throws {
    #expect(await eventually { sheets(text).first?.isKeyWindow == true })
    press(keyCode, characters, in: try #require(sheets(text).first))
    #expect(await eventually { sheets(text).isEmpty })
}
/// 会开窗口的套件逐个跑。它们共用同一个 NSApp：别的套件开着的窗口会让「还有没有窗口在用」的判断出错，也会抢走键盘焦点。
/// 每个用例前后再各收拾一次：开始时本应用都在后台，与用户从别的应用里触发时一样；结束时还开着的窗口算这个用例的错，并替它关掉。
/// 中途抛错的用例执行不到自己的收尾，不在这里统一关，后面核对焦点的用例会跟着失败。
struct OwnsScreen: SuiteTrait, TestTrait, TestScoping {
    @MainActor private static var isBusy = false, waiting: [CheckedContinuation<Void, Never>] = []
    /// 用户原来在用的应用。
    @MainActor private static var other: NSRunningApplication?
    /// 让套件里的每个用例也经过这里，因此还要是 `TestTrait`，否则测试框架一启动就崩溃（已实测）。
    var isRecursive: Bool { true }
    func scopeProvider(for test: Test, testCase: Test.Case?) -> Self? { test.isSuite || testCase != nil ? self : nil }

    @MainActor private static func enter() async {
        if isBusy { await withCheckedContinuation { waiting.append($0) } } else { isBusy = true }
    }
    @MainActor private static func leave() { if waiting.isEmpty { isBusy = false } else { waiting.removeFirst().resume() } }
    func provideScope(for test: Test, testCase: Test.Case?, performing function: @Sendable () async throws -> Void) async throws {
        if testCase == nil { await Self.enter() } else { await Self.stepBack() }
        let result: Result<Void, any Error>
        do { result = .success(try await function()) } catch { result = .failure(error) }
        if testCase != nil {
            let left = await Self.sweep()
            if !left.isEmpty { Issue.record("用例结束后窗口还开着，已代为关闭：\(left.joined(separator: "、"))") }
        } else {
            await Self.stepBack()
            try? FileManager.default.removeItem(at: UserDefaults.testFolder)
            await Self.leave()
        }
        try result.get()
    }

    /// 回到后台，把前台还给用户原来的应用。`NSApp.deactivate()` 不起作用（实测），只能请对方到前台来。
    @MainActor static func stepBack() async {
        if let front = NSWorkspace.shared.frontmostApplication, front != .current { other = front }
        guard NSApp.isActive || isInFront else { return }
        let app = other.flatMap { $0.isTerminated ? nil : $0 } ?? NSWorkspace.shared.runningApplications.first { $0 != .current && $0.activationPolicy == .regular }
        guard let app else { return }
        NSApp.yieldActivation(to: app); app.activate()
        _ = await eventually { !NSApp.isActive && !isInFront }
    }
    /// 关掉留下的窗口，返回它们的名字。菜单栏图标、输入法等系统替应用建的窗口不算。
    @MainActor private static func sweep() async -> [String] {
        func left() -> [NSWindow] { NSApp.windows.filter { $0.isVisible && !$0.className.hasPrefix("NSStatusBar") } }
        // 收起有动画，或要等一轮主循环。
        if await eventually({ left().isEmpty }) { return [] }
        let windows = left(), names = windows.map { "\($0.className)「\($0.title)」" }
        for window in windows {
            if let parent = window.sheetParent { parent.endSheet(window, returnCode: .cancel) } else if let panel = window as? NSSavePanel { panel.cancel(nil) }
            window.close()
        }
        _ = await eventually { left().isEmpty }
        return names
    }
}
extension SuiteTrait where Self == OwnsScreen { static var ownsScreen: Self { Self() } }
