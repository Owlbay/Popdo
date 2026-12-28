import Foundation
import Testing

/// 用户真的偏好、数据目录、剪贴板、钥匙串、全局键、授权、焦点、网络、服务菜单与界面语言，只由 `AppDelegate` 取得再往下传。
/// 别处备一份默认值，测试少传一个参数就会读写用户真实的东西，所以逐个文件核对。
@Suite struct 正式值 {
    static let owner = "AppDelegate.swift"
    /// 只管 App/：出现就是没走参数。
    nonisolated(unsafe) static let formal: [(what: String, pattern: Regex<Substring>)] = [
        ("偏好", /\.standard\b|\bUserDefaults\s*\(\s*\)|@AppStorage\b/),
        ("数据目录", /applicationSupport|\.libraryDirectory|\.cachesDirectory/),
        ("剪贴板", /NSPasteboard\s*\.\s*general|NSPasteboard\b[^\n]*[={(]\s*\.general\b|pasteboard:\s*\.general\b|\.system\s*\(\s*\.general\b|\w*Pasteboard\w*\s*\(\s*\.general\b|\?\?\s*\.general\b/),
        ("钥匙串", /\bKeychainStore\s*\(|\bSecItem\w+/),
        ("全局键", /\bCarbonHotkeys\s*\(|\bRegisterEventHotKey\b/),
        ("授权", /\bSystemPermissions\s*\(|\bSystem\s*\.\s*real\b|\bSystem\s*=\s*\.real\b|system:\s*\.real\b/),
        ("焦点", /\bFocusKeeper\s*\(|\bFocusKeeper\s*\.\s*shared\b|FocusKeeper\s*=/),
        ("网络", /\bSystemTransport\s*\(|\bGitHubTransport\s*\(|\bURLSession\b/),
        ("服务菜单", /\bservicesProvider\b|\bNSRegisterServicesProvider\b/),
        ("登录项", /\bSystemLoginItem\s*\(|\bSMAppService\b/),
        ("界面语言", /\bAppleLanguages\b/),
        ("另开一份", /\bopenApplication\s*\(/),
        ("窗口位置", /autosaveName:\s*String\s*=/),
    ]
    /// 包里只管参数的默认值：正式的实现本来就写在那里。
    nonisolated(unsafe) static let fallback = /UserDefaults\s*=\s*(UserDefaults)?\s*\.standard|NSPasteboard\s*=\s*(NSPasteboard)?\s*\.general/

    /// 注释里可以提到它们。
    static func code(_ text: String) -> String {
        text.split(separator: "\n", omittingEmptySubsequences: false).map { line in
            line.firstRange(of: /(^|\s)\/\/.*$/).map { String(line[..<$0.lowerBound]) } ?? String(line)
        }.joined(separator: "\n")
    }
    static func offences(in text: String) -> [String] {
        let code = code(text)
        // 默认的单词边界按自然语言算，`NSApp.servicesProvider` 会被当成一个词。
        return formal.filter { code.firstMatch(of: $0.pattern.wordBoundaryKind(.simple)) != nil }.map(\.what)
    }

    @Test(arguments: [
        ("init(shell: any Shell, defaults: UserDefaults = .standard) {", ["偏好"]),
        ("init(defaults: UserDefaults? = nil) { self.defaults = defaults ?? UserDefaults() }", ["偏好"]),
        ("@AppStorage(\"isOpen\") private var isOpen = false", ["偏好"]),
        ("static let dataFolder = URL.applicationSupportDirectory.appending(path: \"x\")", ["数据目录"]),
        ("init(owner: Owner, pasteboard: NSPasteboard = .general) {", ["剪贴板"]),
        ("var board: () -> NSPasteboard = { .general }", ["剪贴板"]),
        ("SystemClipboard(owner: $0, pasteboard: .general)", ["剪贴板"]),
        ("app.capabilities.register(.historyEnvironment) { _ in .system(.general) }", ["剪贴板"]),
        ("HistoryEnvironment.system(.general)", ["剪贴板"]),
        ("let feed = SystemPasteboardFeed(.general)", ["剪贴板"]),
        ("pasteboard = given ?? .general", ["剪贴板"]),
        ("secrets: any SecretStore = KeychainStore(),", ["钥匙串"]),
        ("registrar: any HotkeyRegistrar = CarbonHotkeys()", ["全局键"]),
        ("permissions: any PermissionAccess = SystemPermissions(),", ["授权"]),
        ("init(system: System = .real, defaults: UserDefaults, focus: FocusKeeper) {", ["授权"]),
        ("var system: SystemPermissions.System = .real", ["授权"]),
        ("let system = System.real", ["授权"]),
        ("func show(focus: FocusKeeper = .shared) {", ["焦点"]),
        ("let hold = FocusKeeper.shared.hold()", ["焦点"]),
        ("ExternalCenter(directory: relay, transport: SystemTransport(), reviewer: reviewer)", ["网络"]),
        ("Updater(current: version, build: 2, caches: caches, transport: GitHubTransport())", ["网络"]),
        ("NSApp.servicesProvider = provider", ["服务菜单"]),
        ("defaults.set([\"en\"], forKey: \"AppleLanguages\")", ["界面语言"]),
        ("NSWorkspace.shared.openApplication(at: url, configuration: configuration)", ["另开一份"]),
        ("func makeSettings(autosaveName: String = \"popdoSettings\") {", ["窗口位置"]),
        // 不是正式值的相近写法。
        ("/// 用 `UserDefaults = .standard` 会碰到真的", []),
        ("SidebarEntry(\"general\", \"通用\", section: .general)", []),
        ("reveal(.general); let url = \"https://a\"", []),
        ("init(focus: FocusKeeper, pasteboard: NSPasteboard, defaults: UserDefaults) {", []),
    ] as [(String, [String])]) func 认得出各种写法(text: String, expected: [String]) { #expect(Self.offences(in: text) == expected) }

    @Test func 应用里只有AppDelegate取用() {
        let files = 依赖方向.swiftFiles(in: 依赖方向.app)
        for file in files where file.name != Self.owner { #expect(Self.offences(in: file.text).isEmpty, "\(file.name)：由参数收下，正式的在 \(Self.owner) 里传") }
        // 目录写错、写法变了时不至于空跑。每一样都真的在那里传。
        let owner = files.first { $0.name == Self.owner }.map { Set(Self.offences(in: $0.text)) } ?? []
        #expect(owner == Set(Self.formal.map(\.what)).subtracting(["窗口位置"]))
    }
    @Test func 包里的参数不拿正式的当默认值() {
        let files = 依赖方向.swiftFiles(in: 依赖方向.sources)
        #expect(files.contains { $0.name == "PreferenceVault.swift" })
        for file in files { #expect(Self.code(file.text).firstMatch(of: Self.fallback) == nil, "\(file.name)：让调用方传") }
    }
}
