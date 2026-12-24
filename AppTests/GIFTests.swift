import Contracts
import Foundation
@testable import MacToolkit
import Testing

/// 只核对接线，规则在包测试里。不录屏、不要权限、不显示窗口。
@MainActor @Suite final class 动图接入 {
    private let folder = temporaryFolder()
    deinit { try? FileManager.default.removeItem(at: folder) }
    private func make(_ parts: [Registration]) throws -> Composition {
        Composition(shell: RecordingShell(), defaults: try #require(UserDefaults(suiteName: folder.appending(path: "defaults").path)), dataFolder: folder, permissions: NoPermissions(),
                    registrations: [.liveCapture] + parts, plugins: Composition.plugins(from: Composition.pluginHeaders, parts))
    }
    /// 录屏组件不在也成立（完成标准 2）。
    @Test func 单独登记_默认关_没有实例() throws {
        let app = try make([.recordCommon, .recordGIF]), catalog = app.center.catalog
        #expect(catalog.conflicts.isEmpty && ["record.gif.start", "record.gif.convert", "record.gif.openFile"].allSatisfy { catalog.owner(of: $0) == "record.gif" })
        #expect(app.runtime.admission(of: "record.gif") != nil && app.runtime.liveInstance(of: "record.gif") == nil)
    }
    @Test func 与录屏一起登记_不冲突_固定按键不列两遍() throws {
        let app = try make([.recordCommon, .recordVideo, .recordGIF]), catalog = app.center.catalog
        #expect(catalog.conflicts.isEmpty)
        let listed = catalog.actions.filter { $0.scope == "recordResult" && $0.isListed }.compactMap(\.suggestedKey)
        #expect(Set(listed).count == listed.count && !listed.isEmpty)
    }
    /// 菜单、可改绑的动作、固定按键页里，录制各占哪几样。
    @Test func 三张清单里的录制动作_照画板列出() throws {
        let app = try make(Composition.registrations(only: "record")), actions = app.center.catalog.actions.filter { $0.id.rawValue.hasPrefix("record.") }
        #expect(Set(actions.filter { $0.entries.contains(.menu) }.map(\.title)) == Set(["录屏", "录动图", "视频转成动图…"]))
        #expect(Set(actions.filter(app.hotkeys.isBindable).map(\.title)) == Set(["录屏", "录动图", "视频转成动图…", "暂停或继续", "停止"]))
        let fixed = try #require(app.shortcuts.fixed.first { $0.id == .recordResult }).rows
        #expect(fixed.map(\.title) == ["保存", "播放或暂停", "关闭"])
    }
}
