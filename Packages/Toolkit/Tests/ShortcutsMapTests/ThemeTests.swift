import AppKit
import Contracts
import KeyDirectory
@testable import ShortcutsMap
import SwiftUI
import Testing
import ToolkitTestSupport

@MainActor @Suite(.serialized) struct 查快捷键换主题 {
    @Test func 面板与反查() async throws {
        let directory = FakeDirectory([own("区域截图", area), own("窗口截图", down)], fixed: [fixed("复制", "截图选区", KeyCombo(36))], system: [system("应用程序窗口", down)], menu: [menu("存储", "文件", on: save), menu("拷贝", "编辑", on: KeyCombo(8, .command), isEnabled: false)])
        let desk = try Desk(directory), model = try await desk.open()
        #expect(await themeFaults("有冲突") { Offscreen.host(MapView(model: model, field: NSTextField())).window } == [])
        try model.pick("区域截图")
        #expect(await themeFaults("选中") { Offscreen.host(MapView(model: model, field: NSTextField())).window } == [])
        model.listen()
        #expect(await themeFaults("等按键") { Offscreen.host(MapView(model: model, field: NSTextField())).window } == [])
        model.hear(Keystroke(area))
        #expect(await themeFaults("反查") { Offscreen.host(MapView(model: model, field: NSTextField())).window } == [])
    }
    @Test func 没有权限的说明() async throws {
        let desk = try Desk(FakeDirectory([own("区域截图", area)]))
        desk.hosts.permissions.access.granted = []
        let model = try await desk.open()
        #expect(await themeFaults("没有权限") { Offscreen.host(MapView(model: model, field: NSTextField())).window } == [])
    }
    @Test func 设置区() async throws {
        let desk = try Desk(FakeDirectory())
        desk.hosts.permissions.access.granted = []; desk.hosts.permissions.access.askedBefore = [.accessibility]
        let context = desk.bench.settingsContext(for: "shortcuts.map")
        #expect(await themeFaults("设置区") { Offscreen.host(MapPermissionSection(context), width: 588).window } == [])
        try context.preferences.save(MapSettings(holdsCommand: true))
        #expect(await themeFaults("长按 ⌘") { Offscreen.host(MapHoldSection(context), width: 588).window } == [])
        context.close()
    }
}
