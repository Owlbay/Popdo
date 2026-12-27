import Contracts
import Look
import SpeechCommon
@testable import SpeechDictation
import SwiftUI
import Testing
import ToolkitTestSupport
import Words

private let sources = ["Packages/Toolkit/Sources/Plugins/Speech/Dictation"]
private let spoken = "周四下午三点交付，测试环境的账号今晚发出来。"
private let made = [spoken, "文本编辑", "录屏", "Screen Recording", "USB 麦克风", "whisper.cpp", "127.0.0.1:8080", "云端转写", "asr.example.invalid",
                    "Visual Studio Code", "旧接口", "密钥无效", "服务可能已处理过", "没收到完整结果", "⌃⌥⇧⌘M", "⌃⌘M",
                    "warning", "Studio microphone", "Studio microphone with a diagonal slash"]   // 后三个是系统给图标起的名字，标了不念

/// 别的组件与外接出口给的字，测试照当前语言造。
private var recorder: String { Words.language == .en ? "Screen Recording" : "录屏" }

/// 写法见 `LookTests/LanguageRenderTests.swift`。
@MainActor @Suite(.serialized, .enabled(if: Gallery.canDraw, "用 shots.sh 出图时才跑，拉长版还要传还没搬的目录")) struct 各语言出图 {
    private func draw(_ name: String, _ make: () throws -> Offscreen) throws {
        let leaks = try Gallery.draw("SpeechDictationTests-\(name)", from: sources, made: made, make)
        #expect(leaks == [], "\(name)")
    }

    @Test func 浮条() throws {
        let levels = Array(repeating: 0.6, count: 30)
        let states: [(String, PanelState.Strip)] = [
            ("刚开始", .listening(.init(isHold: false, key: "⌃⌘M"))),
            ("点按", .listening(.init(isHold: false, key: "⌃⌘M", draft: spoken, seconds: 8, levels: levels))),
            ("点按-长组合倒数", .listening(.init(isHold: false, key: "⌃⌥⇧⌘M", seconds: 42, levels: levels))),
            ("点按-没绑键", .listening(.init(isHold: false, seconds: 42, levels: levels))),
            ("按住", .listening(.init(isHold: true, seconds: 8, levels: levels))),
            ("按住-倒数", .listening(.init(isHold: true, seconds: 42, levels: levels))),
            ("按住-草稿", .listening(.init(isHold: true, draft: spoken, seconds: 4, levels: levels))),
            ("转写", .transcribing(draft: "")),
            ("转写-草稿", .transcribing(draft: spoken)),
        ]
        for (name, state) in states {
            let model = PanelModel()
            model.state.strip = state
            try draw("浮条-\(name)") { Offscreen.host(StripView(model: model)) }
        }
    }
    @Test func 提示() throws {
        let tips: [(String, Tip)] = [
            ("麦克风权限", .denied(.microphone)), ("语音识别权限", .denied(.speechRecognition)), ("占用", .busy(recorder)), ("没听到", .noSound),
            ("没麦克风", .noMicrophone), ("语言不支持", .unsupported), ("识别用不了", .unavailable), ("没转写", .noResult), ("没服务", .noService),
            ("服务问题", .blocked(service: "旧接口", reason: "密钥无效")), ("外接失败", .failed(title: "没收到完整结果", detail: "服务可能已处理过", canResend: true)),
            ("没发成", .unanswered), ("锁屏", .unsent(.locked)), ("休眠", .unsent(.asleep)), ("断开", .unsent(.disconnected)), ("权限关了", .unsent(.revoked)),
            ("再按", .pressAgain("⌃⌘M")), ("再按-没绑键", .pressAgain(nil)),
        ]
        for (name, tip) in tips {
            try draw("提示-\(name)") {
                let content = PanelWindows.content(tip, tip.button != nil) { _ in }
                return Offscreen.host(StatusStrip(content, kind: .notice, width: PanelWindows.noticeWidth(content)))
            }
        }
    }
    @Test func 结果面板() throws {
        var reviews: [(String, PanelState.Review)] = [
            ("可插入", .init(text: spoken, target: "文本编辑", canTranslate: true, canRedo: true)),
            ("认不出应用", .init(text: spoken, target: "", canTranslate: true, canRedo: true)),
            ("长应用名", .init(text: spoken, target: "Visual Studio Code", canTranslate: true, canRedo: true)),
            ("没有翻译", .init(text: spoken, target: "文本编辑", canRedo: true)),
            ("复制失败", .init(text: spoken, note: .copyFailed, hasCopyFailed: true, canTranslate: true, canRedo: true)),
        ]
        let notes: [(String, Note)] = [
            ("位置变了", .blocked(.changed)), ("密码框", .blocked(.secure)), ("终端", .blocked(.terminal)), ("有选区", .blocked(.hasSelection)),
            ("没找到", .blocked(.notFound)), ("要权限", .blocked(.needsPermission)), ("可能已插入", .unverified("文本编辑")), ("可能已插入-无名", .unverified(nil)),
            ("翻译失败", .translateFailed), ("重录失败", .redoFailed), ("锁屏", .init(text: Interruption.locked.text)), ("休眠", .init(text: Interruption.asleep.text)),
            ("断开", .init(text: Interruption.disconnected.text)), ("权限关了", .init(text: Interruption.revoked.text)),
        ]
        reviews += notes.map { ($0.0, .init(text: spoken, note: $0.1, canTranslate: true, canRedo: true)) }
        for (name, review) in reviews {
            let model = PanelModel()
            model.state.review = review
            try draw("结果-\(name)") { Offscreen.host(ReviewView(model: model).background(.page)) }
        }
    }
    @Test func 设置区() async throws {
        let outside = FakeTranscription(), desk = try await Desk(insertion: FakeInsertion(), transcription: outside)
        try desk.set(DictationSettings(insertsIntoOtherApps: true))
        desk.bench.permissions.granted.remove(.accessibility)
        let context = desk.bench.settingsContext(for: DictationComponent.manifest.id)
        defer { context.close() }
        for (name, choice) in [("外接", RecognitionChoice.service("local")), ("系统-缺权限", .system)] {
            outside.choice = choice
            try draw("设置区-\(name)") { Offscreen.host(DictationSettingsView(context: context, engine: desk.engine), width: 588) }
        }
    }
}
