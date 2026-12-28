import Contracts
import Foundation
@testable import MouseScroll
import ScrollEvents
import Testing
import ToolkitTestSupport

/// 装好的「鼠标」：滚动事件服务、授权、系统设置都是替身，不碰系统。
@MainActor final class Desk {
    static let id: ComponentID = "mouse.scroll"
    /// 收尾的宽限用正式宿主的 3 秒：换主题的用例在主线程上画图，默认的 200 毫秒会被它占完。
    let bench = Bench([PluginManifest(id: "mouse", title: "mouse", components: [MouseScrollComponent.manifest])], types: [MouseScrollComponent.self], grace: .seconds(3))
    let scroll: FakeScrollEvents, fakes: HostFakes
    /// 打开过几次系统设置。
    private(set) var opened = 0
    /// 正在长截图。变了由宿主发通知，与正式的一样。
    var isCapturing = false { didSet { bench.router.changes.send() } }
    init(_ settings: MouseScrollSettings? = .flipping, granted: Bool = true, isOn: Bool = true) throws {
        scroll = bench.addScrollEvents(); fakes = bench.addHostServices()
        bench.permissions.granted = granted ? [.accessibility] : []
        bench.capabilities.register(.systemSettings) { [weak self] _ in SystemSettingsDoor { self?.opened += 1 } }
        bench.capabilities.register(.longCapture) { [weak self] _ in LongCaptureProbe { self?.isCapturing == true } }
        if let settings { try save(settings) }
        if isOn { try bench.runtime.enable([Self.id]) }
    }
    var preferences: any Preferences { fakes.vault.preferences(Self.id, version: 1) }
    func save(_ settings: MouseScrollSettings) throws { _ = MouseScrollSettings.load(from: preferences); try preferences.save(settings) }
    /// 存着的设置，不带「没有正常退出」的次数：正在处理时它总不为零，另看 `crashes`。
    var saved: MouseScrollSettings { var saved = MouseScrollSettings.load(from: preferences); saved.crashes = 0; return saved }
    var crashes: Int { MouseScrollSettings.load(from: preferences).crashes }
    var component: MouseScrollComponent? { bench.instance(MouseScrollComponent.self) }
    var state: ScrollState? { component?.state }

    /// 开启后、启动后由宿主发起的那一次。
    func sync() async throws { try await bench.run(MouseScrollComponent.sync, from: .resume) }
    func toggle(from entry: EntryID = .menu) async throws(ActionError) { try await bench.run(MouseScrollComponent.toggle, from: entry) }
    func perform(_ action: ActionID) async throws(ActionError) { try await bench.run(action, from: .settings) }
    /// 开起来并等到正在处理。
    func start() async throws {
        try await sync()
        try #require(await eventually { self.state == .running })
    }
    /// 会话收尾、再对齐，都办完了。
    func settle() async { for _ in 0..<50 { await Task.yield() } }
    /// 菜单里有没有这一行、打没打勾，与宿主同一个看法。
    var isListed: Bool { bench.router.actions(for: .empty, from: .menu).contains { $0.id == MouseScrollComponent.toggle } }
    var isTicked: Bool { component?.activities.contains { $0.control == MouseScrollComponent.toggle } == true }
}
extension MouseScrollSettings {
    static var flipping: Self { with { $0.flips = true } }
    static var smoothing: Self { with { $0.smooths = true } }
    static var both: Self { with { $0.flips = true; $0.smooths = true } }
    static func with(_ change: (inout Self) -> Void) -> Self { var new = Self(); change(&new); return new }
}
func sample(_ target: ScrollTarget = ScrollTarget(pid: 42, bundleID: "test.notes", path: "/notes", isKnown: true), modifiers: ScrollModifiers = []) -> ScrollSample {
    ScrollSample(pixels: ScrollVector(vertical: 10, horizontal: -5), lines: ScrollVector(vertical: 1, horizontal: -1), seconds: 1, modifiers: modifiers, target: target)
}
