import AppKit
import Contracts
import LiveCapture
@testable import MacToolkit
@testable import RecordCommon
@testable import RecordVideo
import Testing

/// 只核对接线，规则在包测试里。不录屏、不要权限、不显示窗口。
@MainActor @Suite final class 录制接入 {
    private let folder = temporaryFolder()
    deinit { try? FileManager.default.removeItem(at: folder) }
    private func make() throws -> Composition {
        Composition(shell: RecordingShell(), defaults: try #require(UserDefaults(suiteName: folder.appending(path: "defaults").path)), dataFolder: folder, permissions: NoPermissions(),
                    registrations: [.liveCapture, .recordCommon, .recordVideo], plugins: Composition.plugins(from: Composition.pluginHeaders, [.recordCommon, .recordVideo]))
    }
    @Test func 公共部分没有开关_设置区各有归属() throws {
        let app = try make(), catalog = app.center.catalog
        #expect(catalog.conflicts.isEmpty && catalog.owner(of: "record.pause") == "record.controls" && catalog.owner(of: "record.video.start") == "record.video")
        #expect(app.registered.flatMap(\.settings).map(\.component) == ["record.controls", "record.video"])
        #expect(app.runtime.admission(of: "record.video") != nil && app.runtime.liveInstance(of: "record.video") == nil)   // 默认关，没有实例
    }
}

/// 真的窗口：开在正中、收得到键盘，关了不留。
@MainActor @Suite(.serialized, .ownsScreen) struct 录制结果的窗口 {
    private final class Log: ResultCommands {
        var closes = 0
        func save() {}
        func togglePlay() {}
        func requestClose() { closes += 1 }
    }
    @Test func 顶栏与红绿灯同一行_关闭按钮先问() async throws {
        let log = Log(), view = ResultView(title: "视频", detail: "1240 × 760，18.4 MB", stage: NSView(), ratio: 1240.0 / 760, foot: NSView())
        let window = ResultWindow(view, title: "视频", commands: log)
        window.show()
        #expect(await eventually { window.isKeyWindow } && window.isVisible)
        window.layoutIfNeeded()
        let light = try #require(window.standardWindowButton(.closeButton))
        #expect(abs(light.convert(light.bounds, to: view).midY - 26) <= 1 && view.frame.size == CGSize(width: 900, height: 530))
        light.performClick(nil)
        #expect(log.closes == 1 && window.isVisible)
        window.close()
        #expect(!window.isVisible)
    }
}
