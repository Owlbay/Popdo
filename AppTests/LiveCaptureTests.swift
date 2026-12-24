import AppKit
import Contracts
@testable import LiveCapture
import Look
@testable import MacToolkit
import Testing

@MainActor private func launch(_ permissions: NoPermissions, in folder: URL) throws -> Composition {
    Composition(shell: RecordingShell(), defaults: try #require(UserDefaults(suiteName: folder.appending(path: "defaults").path)), dataFolder: folder, permissions: permissions, plugins: [])
}
@MainActor private func service(_ app: Composition, _ capabilities: Set<CapabilityID> = [Capability.liveCapture.id]) throws -> any LiveCaptureService {
    try app.capabilities.context(for: app.ledger.host, manifest: ComponentManifest(id: "test", title: "", enabledByDefault: true, actions: [], optional: capabilities)).service(.liveCapture)
}
private let plan = LivePlan(title: "录屏", frame: LiveFrameSpec(fps: 30))

/// 只核对接线，规则在包测试里。没有权限时走不到读屏幕那一步，不显示窗口。
@MainActor @Suite final class 实时采集接入 {
    private let folder = temporaryFolder(), permissions = NoPermissions()
    deinit { try? FileManager.default.removeItem(at: folder) }

    @Test func 按声明领取_没有权限不占席位也不请求() async throws {
        let app = try launch(permissions, in: folder)
        #expect(throws: ActionError.missing("service.liveCapture")) { try service(app, []) }
        let live = try service(app)
        await #expect(throws: ActionError.needsPermission(.screenCapture)) { _ = try await live.prepare(plan, for: Invocation(action: "record", source: .menu)) }
        #expect(app.liveOccupancy() == nil && permissions.asked == 0 && app.capabilities.status(Capability.liveCapture.id) == nil)
    }
    @Test func 倒计时记在自己的偏好里() throws {
        try service(try launch(permissions, in: folder)).countdown = .ten
        #expect(try service(try launch(permissions, in: folder)).countdown == .ten)
    }
}

/// 真的窗口：不抢前台、收得到按键、跟着目标走。权限是替身，不采屏。
@MainActor @Suite(.serialized, .ownsScreen) final class 实时采集的窗口 {
    private let folder = temporaryFolder(), permissions = NoPermissions()
    deinit { try? FileManager.default.removeItem(at: folder) }
    private func panels<P: NSPanel>(_ type: P.Type) -> [P] { NSApp.windows.compactMap { $0 as? P }.filter(\.isVisible) }
    private func press(_ key: UInt16, _ characters: String, in window: NSWindow) {
        window.sendEvent(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil,
                                          characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: key)!)
    }

    @Test func 取景层盖住每块屏_占着席位_Esc全部收起() async throws {
        permissions.granted = [.screenCapture]
        let app = try launch(permissions, in: folder), call = Invocation(action: "record", source: .menu)
        let preparation = try await service(app).prepare(plan, for: call)
        #expect(app.liveOccupancy() == .busy(.host, call.id))
        let shown = panels(FramingPanel.self)
        #expect(Set(shown.map(\.frame.origin.x)) == Set(NSScreen.screens.map(\.frame.origin.x)))
        #expect(shown.allSatisfy { $0.styleMask.contains(.nonactivatingPanel) })   // 点按时不激活靠它，合成的事件试不出来
        try await Task.sleep(for: .milliseconds(500))                                   // 激活要等系统转一圈才看得出来
        #expect(!isInFront)
        let key = try #require(shown.first { $0.isKeyWindow })
        press(49, " ", in: key)   // 空格框出正中一块
        press(53, "\u{1b}", in: key)
        await #expect(throws: ActionError.cancelled) { _ = try await preparation.outcome() }
        #expect(panels(FramingPanel.self).isEmpty && app.liveOccupancy() == nil)
    }
    /// 取景层盖着整块屏、与菜单同级，提示窗要排在它上面才点得着；点了「回到录屏」键盘回到取景层，不还给原来的应用。
    @Test func 提示窗排在取景层上面_回去后键盘在取景层() async throws {
        permissions.granted = [.screenCapture]
        let app = try launch(permissions, in: folder), preparation = try await service(app).prepare(plan, for: Invocation(action: "record", source: .menu)), focus = FocusKeeper()
        let alert = NSAlert()
        alert.messageText = "自动测试提示窗，会立即消失"
        alert.addButton(withTitle: "回到录屏")
        let hold = focus.hold(), asking = Task { _ = await Prompt.show(alert, focus: focus); preparation.reveal(); hold.end() }
        #expect(await eventually { !sheets(alert.messageText).isEmpty })
        let cover = try #require(panels(FramingPanel.self).first)
        #expect(try #require(sheets(alert.messageText).first).level > cover.level)
        try await click("回到录屏", in: alert.messageText)
        await asking.value
        try await Task.sleep(for: .milliseconds(500))
        let key = try #require(panels(FramingPanel.self).first { $0.isKeyWindow })
        press(53, "\u{1b}", in: key)
        await #expect(throws: ActionError.cancelled) { _ = try await preparation.outcome() }
        #expect(await eventually { !focus.isListening } && panels(FramingPanel.self).isEmpty)
    }
    @Test func 黄框不接鼠标_控制条跟着目标_确认条临时替下它() async throws {
        let screen = try #require(LiveEnvironment.system.screens().first), surface = ScreenSurface(), view = FloatingBarButton("停止") {}
        func place(_ x: CGFloat) -> LivePlace { LivePlace(screen: screen, rect: CGRect(x: x, y: 200, width: 600, height: 400)) }
        surface.outline(.solid, at: place(200), isWindow: true)
        surface.attach(view, at: .below)
        let outline = try #require(panels(OutlinePanel.self).first), bar = try #require(view.window), before = bar.frame.minX
        try await Task.sleep(for: .milliseconds(500))                         // 理由同上
        #expect(outline.ignoresMouseEvents && bar.isVisible && !isInFront)
        surface.outline(.dashed, at: place(300), isWindow: true)
        #expect(bar.frame.minX == before + 100 / screen.display.scale)
        let asking = Task { await surface.confirm("600 × 400") }
        #expect(await eventually { !bar.isVisible && !self.panels(FloatingPanel.self).isEmpty })
        surface.close()
        #expect(await !asking.value)
        #expect(panels(OutlinePanel.self).isEmpty && panels(FloatingPanel.self).isEmpty)
    }
}
