import Contracts
import CoreGraphics
import Testing
import ToolkitTestSupport
import TranslateCommon
@testable import TranslatePanel
import TranslateTestSupport

/// 只问清单与路由，不造组件实例。
@MainActor @Suite struct PanelManifestTests {
    @Test("引擎全关了入口就不可用，开一个又可用") func availability() async throws {
        let bench = TranslateBench([TranslatePanelComponent.self]).bench, router = bench.router
        #expect(router.availability(of: "translate.text", kind: .text, from: .service) == nil)
        try await bench.runtime.disable(["translate.system", "translate.remote"])
        #expect(router.availability(of: "translate.text", kind: .text, from: .service) != nil)
        try bench.runtime.enable(["translate.remote"])
        #expect(router.availability(of: "translate.text", kind: nil, from: .menu) == nil)
    }
    @Test("一个引擎都没装：入口不可用，连组件都不创建") func noEngines() async throws {
        let bench = TranslateBench([TranslatePanelComponent.self], engines: []).bench
        // 先确认走不通再发起：万一走得通，下一句就开出真窗口了。
        try #require(bench.router.availability(of: "translate.text", kind: .text, from: .service) != nil)
        await #expect(throws: ActionError.self) { try await bench.run("translate.text", from: .service, input: .text("a")) }
        #expect(bench.instance(TranslatePanelComponent.self) == nil)
    }
    @Test("动作进得了菜单、搜索、快捷键、选词、交入与结果窗，不带副作用") func manifest() throws {
        let action = try #require(TranslatePanelComponent.manifest.actions.first)
        #expect(action.entries == [.menu, .search, .hotkey, .service, .intake, .resultPanel])
        #expect(action.effects.isEmpty && action.suggestedKey == nil && action.requires == [.translateEngine])
        #expect(action.followsSource)   // 没有它，路由会把来源的版本去掉，图改了也不知道
        #expect(TranslatePanelComponent.manifest.isShared && TranslatePanelComponent.manifest.background == nil)
    }
    @Test("取词的权限写了用途，只算可选：不给也不算需要处理，动作照样能用") func access() {
        let manifest = TranslatePanelComponent.manifest
        #expect(manifest.permissions[.accessibility] == "按快捷键翻译时读取选中的文字" && manifest.optionalPermissions == [.accessibility])
        #expect(manifest.optional.isSuperset(of: [Capability.selectedText.id, Capability.permissions.id]))
        #expect(manifest.actions.allSatisfy { !$0.permissions.contains(.accessibility) })
    }
    @Test("改一项偏好不冲掉另一项") func preferences() {
        let store = TranslateBench().bench.fakes.vault.preferences("translate.panel", version: 1)
        #expect(PanelPreferences.load(store) == PanelPreferences())
        PanelPreferences.update(store) { $0.size = [700, 500] }
        PanelPreferences.update(store) { $0.target = "ja" }
        PanelPreferences.update(store) { $0.fillsSelection = false }
        PanelPreferences.update(store) { $0.hidesAccessHint = true }
        #expect(PanelPreferences.load(store) == PanelPreferences(target: "ja", size: [700, 500], fillsSelection: false, hidesAccessHint: true))
    }
}

@Suite struct PanelLayoutTests {
    @Test("宽 640 起左右并排，否则上下排") func arrangement() {
        #expect(PanelLayout.arrangement(width: 640) == .columns && PanelLayout.arrangement(width: 639) == .rows)
        #expect(PanelLayout.arrangement(width: PanelLayout.standard.width) == .columns)
    }
    @Test("存着的尺寸不合规矩时收到允许的范围里") func clamps() {
        #expect(PanelLayout.clamp(CGSize(width: 100, height: 100)) == CGSize(width: 360, height: 360))
        #expect(PanelLayout.clamp(PanelLayout.standard) == PanelLayout.standard)
        #expect(PanelPreferences(size: [1]).windowSize == PanelLayout.standard)
        #expect(PanelPreferences(size: [400, 420]).windowSize == CGSize(width: 400, height: 420))
    }
}
