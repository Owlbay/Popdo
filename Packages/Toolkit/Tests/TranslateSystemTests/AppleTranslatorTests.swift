import Contracts
import Foundation
import Testing
import ToolkitTestSupport
import TranslateCommon
@testable import TranslateSystem

/// 只测不经过系统翻译的部分：真的翻译可能弹出下载框，留给真机。
@MainActor @Suite struct 系统框架的封装 {
    @Test("批量结果按段序号对回原来的次序") func align() {
        #expect(AppleTranslator.align([("1", "乙"), ("0", "甲")], count: 2) == ["甲", "乙"])
    }
    @Test("少一段、编号不认识，都不凑数", arguments: [[("0", "甲")], [("0", "甲"), (nil, "乙")], [("0", "甲"), ("2", "乙")]] as [[(String?, String)]])
    func broken(_ replies: [(String?, String)]) {
        #expect(AppleTranslator.align(replies.map { (id: $0.0, text: $0.1) }, count: 2) == nil)
    }
    @Test("判断语言，只有数字和符号时判断不出", arguments: [
        ("The password you entered is incorrect.", "en"), ("パスワードが正しくありません。", "ja"), ("你输入的密码不正确，请重试。", "zh-Hans"), ("您輸入的密碼不正確，請再試一次。", "zh-Hant"), ("12345 …", nil),
        ("Merge conflict", "en"), ("Settings", "en"), ("Привет", "ru"), ("取消", "zh-Hans"), ("文件", "zh-Hans"), ("設定", "zh-Hant"), ("こんにちは", "ja"),
    ] as [(String, LanguageID?)])
    func detect(_ text: String, _ language: LanguageID?) { #expect(AppleTranslator.guess(text, among: Languages.all) == language) }
    @Test("没把握就说认不出，不拿猜的语言去要语言包", arguments: ["Password", "Error", "Invalid token", "OK", "Cancel"])
    func unsure(_ text: String) { #expect(AppleTranslator.guess(text, among: Languages.all) == nil) }
    @Test("确实是系统不支持的语言，照实认出来，不硬套成相近的", arguments: [
        ("El gat dorm sobre la taula de la cuina i no vol menjar.", "ca"), ("Jeg vil gerne have en kop kaffe", "da"), ("བོད་སྐད་ཡིག", "bo"),
    ])
    func foreign(_ text: String, _ language: LanguageID) { #expect(AppleTranslator.guess(text, among: Languages.all) == language) }
    @Test("等系统的时候被取消，当场返回并撤下借用的视图") func cancelled() async {
        let stage = CountingStage()   // 不进窗口，系统因此不会开始
        let task = Task { () -> TranslationFailure? in
            do throws(TranslationFailure) { _ = try await AppleTranslator().translate(["a"], from: "en", to: "zh-Hans", allowsDownload: false, on: stage); return nil } catch { return error }
        }
        #expect(await eventually { stage.mounts == 1 })
        task.cancel()
        #expect(await task.value == .cancelled)
        #expect(stage.unmounts == 1)
    }

    @Test("「管理…」只打开系统设置，按钮在旁白里说得清是什么") func manage() throws {
        var opened: [URL] = []
        let row = Offscreen.host(LanguagePacksRow { opened.append($0) }, width: 588)
        #expect(row.size.height == 36)
        let button = try #require(row.elements.first { $0.role == .button })
        #expect(button.label == "管理语言包")
        button.press()
        #expect(opened == [LanguagePacksRow.settings])
    }
}
