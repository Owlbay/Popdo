import AppKit
import Contracts
import Look
@testable import MouseScroll
import ScrollEvents
import SwiftUI
import Testing
import ToolkitTestSupport

@MainActor @Suite(.serialized) struct 鼠标换主题 {
    /// 页顶几种样子：正常、警告条、已暂停加同类、两项都关；名单里有一行，滑块亮着与淡着都有。
    @Test(arguments: ["正常", "用不了", "暂停", "都关"]) func 设置页(_ what: String) async throws {
        let desk = try Desk(.with {
            $0.flips = what != "都关"; $0.smooths = what == "正常"; $0.isPaused = what == "暂停"
            $0.excluded = [ExcludedApp(bundleID: "test.notes", name: "Notes")]
        })
        try await desk.sync()
        await desk.settle()
        if what == "暂停" { desk.scroll.others = ["甲工具", "乙工具"] }
        if what == "用不了" { desk.scroll.session?.report(.refused(.partial)) }
        let context = desk.bench.settingsContext(for: Desk.id); defer { context.close() }
        #expect(await themeFaults(what) {
            let view = MouseScrollSettingsView(context: context, apps: .fake).frame(maxHeight: .infinity, alignment: .top)
            return Offscreen.host(view, width: 588, height: 620).window
        } == [])
    }
}
