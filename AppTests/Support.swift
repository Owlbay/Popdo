import AppKit
import Contracts
@testable import MacToolkit

@MainActor final class RecordingShell: Shell {
    private(set) var calls: [String] = []
    func openSearch() { calls.append("search") }
    func openSettings() { calls.append("settings") }
    func openPlugins() { calls.append("plugins") }
    func quit() { calls.append("quit") }
}
@MainActor final class NoPermissions: PermissionAccess {
    private(set) var asked = 0, opened: [Permission] = []
    func isGranted(_ permission: Permission) -> Bool { false }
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
    private(set) lazy var focus = FocusKeeper(front: { [unowned self] in front }, isActive: { [unowned self] in isActive },
                                              give: { [unowned self] in given.append($0) }, notifications: center)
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
