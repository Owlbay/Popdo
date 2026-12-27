import AppKit
import Contracts
import Look
import MicrophoneAccess
import SpeechCommon
@testable import SpeechDictation
import SwiftUI
import Testing
import ToolkitTestSupport
import Words

@MainActor @Suite("听写：设置区") struct SettingsTests {
    private func model(_ desk: Desk) -> (DictationSettingsModel, SettingsContext) {
        let context = desk.bench.settingsContext(for: DictationComponent.manifest.id)
        return (DictationSettingsModel(context, engine: desk.engine), context)
    }
    /// 设置区里真的那个「识别」菜单。
    private func menu(_ model: DictationSettingsModel, _ desk: Desk) throws -> NSPopUpButton {
        let view = Offscreen.host(DictationSettingsView(model: model), width: 588)
        func find(_ view: NSView) -> NSPopUpButton? { if let found = view as? ChoiceButton { found } else { view.subviews.lazy.compactMap(find).first } }
        return try #require(find(view.view))
    }
    private func choose(_ menu: NSPopUpButton, _ title: String) throws {
        menu.select(try #require(menu.menu?.items.first { $0.title == title }))
        menu.sendAction(menu.action, to: menu.target)
    }
    private func pick(_ choices: [MenuChoice], _ title: String) throws { try #require(choices.first { $0.title == title }).run() }

    @Test("语言：打开菜单才查能力；只列本机识别得了的，已选的即使不支持也列；改了下次听写就用") func language() async throws {
        let desk = try await Desk(), (model, context) = model(desk)
        defer { context.close() }
        #expect(model.language == "跟随系统" && desk.engine.asked.isEmpty)
        #expect(model.languages.map(\.title) == ["跟随系统", DictationSettingsModel.name("en-US"), DictationSettingsModel.name("zh-CN")])
        try pick(model.languages, DictationSettingsModel.name("en-US"))
        #expect(model.language == DictationSettingsModel.name("en-US") && model.languages.filter(\.isOn).count == 1)
        try await desk.listen()
        #expect(desk.engine.begun == ["en-US"])
        desk.engine.supports["en-US"] = nil
        #expect(model.languages.contains { $0.isOn && $0.title == DictationSettingsModel.name("en-US") })
    }
    @Test("语言名跟界面语言，按它排") func languageNames() async throws {
        let desk = try await Desk(), (model, context) = model(desk)
        defer { context.close() }
        desk.engine.languages = ["zh-CN", "ja-JP", "en-US", "fr-FR", "de-DE"]
        for id in desk.engine.languages { desk.engine.supports[id] = .ready }
        #expect(model.languages.dropFirst().map(\.title) == (Words.language == .en ? ["Chinese (China mainland)", "English (United States)", "French (France)", "German (Germany)", "Japanese (Japan)"]
            : ["德语（德国）", "法语（法国）", "日语（日本）", "英语（美国）", "中文（中国大陆）"]))
    }
    @Test("麦克风：跟随系统与各设备；拔掉的仍列着叫得出名字") func microphone() async throws {
        let desk = try await Desk(), (model, context) = model(desk)
        defer { context.close() }
        #expect(model.inputs.map(\.title) == ["跟随系统", "USB 麦克风"] && model.input == "跟随系统")
        try pick(model.inputs, "USB 麦克风")
        #expect(model.input == "USB 麦克风")
        try desk.set(DictationSettings(microphone: .init(id: "old", name: "旧麦克风")))
        context.changes.send()
        #expect(model.input == "旧麦克风" && model.inputs.map(\.title) == ["跟随系统", "USB 麦克风", "旧麦克风"])
        try pick(model.inputs, "跟随系统")
        #expect(model.input == "跟随系统")
    }
    @Test("识别：系统、各服务、服务设置；用外接时语言全部列出、不问系统识别器") func recognition() async throws {
        let outside = FakeTranscription(), desk = try await Desk(transcription: outside), (model, context) = model(desk)
        defer { context.close() }
        outside.services.append(TranscriptionService(id: "old", title: "旧接口", detail: "old.example.invalid", problem: "密钥无效"))
        outside.changes.send()
        #expect(model.recognition == .service("local") && model.recognitions == [
            ChoiceItem(.system, "系统", note: "不联网"), ChoiceItem(.service("local"), "whisper.cpp", note: "127.0.0.1:8080"),
            ChoiceItem(.service("cloud"), "云端转写", note: "asr.example.invalid"), ChoiceItem(.service("old"), "旧接口", note: "密钥无效", isEnabled: false)])
        let menu = try menu(model, desk)
        #expect(menu.frame.width < 200)   // 贴着字靠右，不撑满一行
        #expect(menu.titleOfSelectedItem == "whisper.cpp" && menu.menu?.items.first { $0.title == "旧接口" }?.isEnabled == false)
        #expect(menu.menu?.items.first { $0.title == "旧接口" }?.badge?.stringValue == "密钥无效")
        #expect(model.languages.count == 5 && desk.engine.asked.isEmpty)
        try choose(menu, "系统")
        #expect(outside.choice == .system && model.recognition == .system)
        outside.choice = .service("old"); outside.changes.send()
        #expect(try self.menu(model, desk).selectedItem?.isEnabled == true)   // 选着的那一家坏了，名称也不发灰
        try choose(menu, "服务设置…")
        #expect(desk.bench.fakes.reveal.targets == [.services(purpose: "transcribe")])
    }
    @Test("按键方式：交给宿主的控件，动作是听写自己的，两段的字照画板") func trigger() {
        var asked: [TriggerPicker] = []
        let view = Offscreen.host(DictationTriggerRow().environment(\.triggerPicker) { asked.append($0); return AnyView(Text("控件")) }, width: 588)
        let texts = view.elements.compactMap { $0.value as? String ?? $0.label }
        #expect(texts.contains("按键方式") && texts.contains("控件"))
        #expect(asked.last?.action == "speech.dictation.start" && asked.last?.hold == "按住说话" && asked.last?.press == "点按开始和停止")
    }
    @Test("插入：打开那一下问一次辅助功能，没给就写在行里，不再弹") func insertion() async throws {
        let desk = try await Desk(insertion: FakeInsertion()), (model, context) = model(desk)
        defer { context.close() }
        desk.bench.permissions.granted.remove(.accessibility)
        #expect(model.hasInsertion && !model.lacksAccessibility && desk.bench.permissions.asked.isEmpty)
        model.setInserts(true)
        #expect(await eventually { desk.bench.permissions.asked == [.accessibility] })
        #expect(model.inserts && model.lacksAccessibility)
        model.setInserts(false); model.setInserts(true)
        for _ in 0..<20 { await Task.yield() }
        #expect(desk.bench.permissions.asked == [.accessibility])
        model.allow()
        #expect(desk.bench.fakes.reveal.targets == [.permission(.accessibility)])
        desk.bench.permissions.granted.insert(.accessibility)
        desk.bench.fakes.permissions.changes.send()
        #expect(!model.lacksAccessibility)
    }
    @Test("领不到插入与外接时没有那两行；看设置不创建组件") func rows() async throws {
        func titles(_ desk: Desk) -> [String] {
            let context = desk.bench.settingsContext(for: DictationComponent.manifest.id)
            defer { context.close() }
            let texts = Offscreen.host(DictationSettingsView(context: context, engine: desk.engine), width: 588).elements.compactMap { $0.value as? String ?? $0.label }
            return ["识别", "语言", "麦克风", "插入到其他应用"].filter(texts.contains)
        }
        #expect(titles(try await Desk()) == ["语言", "麦克风"])
        #expect(titles(try await Desk(insertion: FakeInsertion(), transcription: FakeTranscription())) == ["识别", "语言", "麦克风", "插入到其他应用"])
        let bench = Bench(plugin: "speech", DictationComponent.self)
        bench.addMicrophone()
        let context = bench.settingsContext(for: DictationComponent.manifest.id)
        _ = Offscreen.host(DictationSettingsView(context: context, engine: FakeEngine()), width: 588)
        #expect(context.liveInstance() == nil)
        context.close()
    }
    @Test("菜单打开时才填，选中的打勾") func menu() {
        var asked = 0
        let made = MenuButton.Coordinator()
        made.choices = { asked += 1; return [MenuChoice(title: "跟随系统", isOn: true) {}, MenuChoice(title: "英语") {}] }
        let menu = NSMenu()
        #expect(asked == 0)
        made.menuNeedsUpdate(menu)
        #expect(asked == 1 && menu.items.map(\.title) == ["跟随系统", "英语"] && menu.items.map(\.state) == [.on, .off])
    }
}
