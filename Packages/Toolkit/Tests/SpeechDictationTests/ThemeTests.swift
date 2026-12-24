import Look
@testable import SpeechDictation
import SwiftUI
import Testing
import ToolkitTestSupport

@MainActor @Suite("听写：换主题", .serialized) struct ThemeTests {
    @Test("收音条与提示") func strip() async {
        for (name, state) in [("按住", PanelState.Strip.listening(.init(isHold: true, seconds: 12, levels: Array(repeating: 0.6, count: 30)))), ("带草稿", .listening(.init(isHold: false, key: "⌃⌘M", draft: "周四下午")))] {
            let model = PanelModel()
            model.state.strip = state
            #expect(await themeFaults(name) { FloatingPanel(content: PanelHost(rootView: StripView(model: model))) } == [])
        }
        #expect(await themeFaults("提示") { StatusStrip(PanelWindows.content(.denied(.microphone), true) { _ in }, kind: .notice, width: 340) } == [])
    }
    @Test("结果面板") func review() async {
        let model = PanelModel()
        model.state.review = .init(text: "周四下午三点交付", note: Note(text: "插入需要「辅助功能」权限", hasAllow: true), target: "文本编辑", canTranslate: true, canRedo: true)
        #expect(await themeFaults("结果面板") { ReviewPanel(content: PanelHost(rootView: ReviewView(model: model)), style: .init(takesKeyboard: true)) } == [])
    }
    @Test("设置区") func settings() async throws {
        let desk = try await Desk(insertion: FakeInsertion(), transcription: FakeTranscription()), context = desk.bench.settingsContext(for: DictationComponent.manifest.id)
        defer { context.close() }
        #expect(await themeFaults("设置区") { Offscreen.host(DictationSettingsView(context: context, engine: desk.engine), width: 588).window } == [])
    }
}
