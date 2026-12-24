import AppKit
import Contracts
@testable import MacToolkit
import Testing

/// 用户从别的应用里触发，本应用一直在后台：打开的窗口必须到前台并拿到键盘。
/// `.ownsScreen` 保证每个用例开始时本应用都在后台，因此与先后顺序无关。画布与截图的保存面板在各自的套件里测。
@MainActor @Suite(.serialized, .ownsScreen) struct 后台时打开窗口 {
    let desk = FakeDesk()
    init() { #expect(!isInFront) }
    func app() -> Composition {
        let app = Composition(shell: RecordingShell(), defaults: .fresh, permissions: NoPermissions(), focus: desk.focus, plugins: [])
        app.useSystemKeys()   // 打开设置就停在快捷键页，那一页会读系统快捷键
        return app
    }

    @Test func 设置窗口拿到键盘_切走后再次打开也一样() async throws {
        let settings = app().makeSettings(autosaveName: ""); defer { settings.window?.close() }
        for _ in 0..<2 {
            settings.present()
            let window = try #require(settings.window)
            #expect(await eventually { isInFront && window.isKeyWindow })
            await OwnsScreen.stepBack()
            #expect(!isInFront && window.isVisible)
        }
    }

    @Test func 提示窗拿到键盘() async throws {
        let alert = NSAlert()
        alert.messageText = "自动测试的提示"; alert.addButton(withTitle: "好")
        let asking = Task { await Prompt.show(alert, focus: desk.focus) }
        #expect(await eventually { isInFront && alert.window.isKeyWindow })
        asking.cancel(); _ = await asking.value
    }

    @Test func 文件面板拿到键盘() async throws {
        let panel = NSSavePanel(), asking = Task { await Prompt.show(panel, focus: desk.focus) }
        #expect(await eventually { isInFront && panel.isKeyWindow })
        asking.cancel(); _ = await asking.value
    }

    /// 说明窗开着时用户回到别的应用，又做了一次同样的事。
    @Test func 再次要同一项授权_已开着的说明窗回到最前() async throws {
        let permissions = SystemPermissions(system: .init(isGranted: { _ in false }, request: { _ in false }, wasAsked: { _ in nil }), defaults: .fresh, focus: desk.focus, open: { _ in })
        let first = Task { await permissions.request(.accessibility, reason: "自动测试的用途") }
        #expect(await eventually { isInFront && sheets("自动测试的用途").first?.isKeyWindow == true })
        await OwnsScreen.stepBack()
        #expect(!isInFront)
        #expect(await permissions.request(.accessibility, reason: "自动测试的用途") == false)
        #expect(await eventually { isInFront && sheets("自动测试的用途").first?.isKeyWindow == true })
        first.cancel(); _ = await first.value
    }

    @Test func 还没显示就被取消的询问_不抢前台() async {
        for show in [{ _ = await Prompt.show(NSSavePanel(), focus: desk.focus) }, { _ = await Prompt.show(NSAlert(), focus: desk.focus) }] as [@MainActor () async -> Void] {
            let asking = Task { while !Task.isCancelled { await Task.yield() }; await show() }
            asking.cancel(); await asking.value
        }
        try? await Task.sleep(for: .milliseconds(200))   // 强制激活在下一轮主循环才生效，没有事件可等
        #expect(!isInFront)
    }

    @Test func 搜索面板拿到键盘但不抢前台() async {
        let front = NSWorkspace.shared.frontmostApplication, panel = SearchPanel(center: app().center, sources: []); defer { panel.dismiss() }
        panel.present()
        #expect(await eventually { panel.isKeyWindow })
        try? await Task.sleep(for: .milliseconds(200))
        #expect(NSWorkspace.shared.frontmostApplication == front)
    }
}
