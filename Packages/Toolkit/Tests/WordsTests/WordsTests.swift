import Foundation
import Testing
@testable import Words

private let isChinese = Words.language == .zhHans && !Words.isLong

/// 这个目标自带一份小翻译表。指定语言取的，在哪种语言的进程里都跑。
@Suite struct 指定语言取字 {
    private func en(_ value: String.LocalizationValue) -> String { Words.text(value, in: .module, language: .en) }
    private func zh(_ value: String.LocalizationValue) -> String { Words.text(value, in: .module, language: .zhHans) }

    @Test func 普通句与带名字的句子() {
        #expect(en("区域截图") == "Capture Area" && zh("区域截图") == "区域截图")
        #expect(en("删除「\("甲")」") == "Delete “甲”" && zh("删除「\("甲")」") == "删除「甲」")
    }
    @Test(arguments: [(0, "0 items", "共 0 项"), (1, "1 item", "共 1 项"), (2, "2 items", "共 2 项"), (1234, "1,234 items", "共 1,234 项")])
    func 单复数与千分位(count: Int, english: String, chinese: String) {
        #expect(en("共 \(count) 项") == english && zh("共 \(count) 项") == chinese)
    }
    @Test func 同字不同义() {
        let off = LocalizedStringResource("words.off", defaultValue: "关闭", comment: "关掉一项功能")
        #expect(Words.text(key: off, in: .module, language: .en) == "Off")
        #expect(Words.text(key: off, in: .module, language: .zhHans) == "关闭")
    }
    @Test func 缺译回到中文_不露出键名() {
        #expect(en("还没译") == "还没译" && en("还没译 \(3) 个") == "还没译 3 个")
        #expect(Words.text(key: .init("words.missing", defaultValue: "没有这条"), in: .module, language: .en) == "没有这条")
    }
    @Test func 拉长版每条带方括号() {
        #expect(Words.shown("截图", long: true) == "［截图截图］" && Words.shown("截图", long: false) == "截图")
    }
    @Test func 别名按顿号或逗号分开() {
        #expect(Words.split(zh("截屏、抓图、框选")) == ["截屏", "抓图", "框选"])
        #expect(Words.split(en("截屏、抓图、框选")) == ["screen grab", "snapshot"])
        #expect(Words.split("、 ").isEmpty)
    }
    @Test func 只供搜索的字不含当前语言的_也不含没译的() {
        #expect(Words.others(than: .zhHans) { Words.text("区域截图", in: .module, language: $0) } == ["Capture Area"])
        #expect(Words.others(than: .en) { Words.text("区域截图", in: .module, language: $0) } == ["区域截图"])
        #expect(Words.others(than: .zhHans) { Words.text("还没译", in: .module, language: $0) }.isEmpty)
    }
}

@Suite struct 当前语言 {
    @Test(arguments: [("zh-Hans", Language.zhHans), ("zh-Hans-JP", .zhHans), ("zh-CN", .zhHans), ("zh", .zhHans), ("en", .en), ("en-GB", .en), ("en_JP", .en),
                      ("zh-Hant", nil), ("zh-Hant-TW", nil), ("zh-TW", nil), ("zh-HK", nil), ("ja-JP", nil), ("fr", nil), ("Base", nil), ("", nil)])
    func 语言值只看语言和文字(value: String, language: Language?) { #expect(Language(identifier: value) == language) }

    @Test func 主程序包什么都没声明时是中文() {
        #expect(Words.launch(forced: nil, declared: [], chosen: ["en"]) == (.zhHans, false))
        // 只有开发语言、没有中文的壳子（包测试的宿主）也一样。
        #expect(Words.launch(forced: nil, declared: ["en"], chosen: ["en"]) == (.zhHans, false))
    }
    @Test func 声明了就照系统选的() {
        #expect(Words.launch(forced: nil, declared: ["zh-Hans", "en"], chosen: ["en"]) == (.en, false))
        #expect(Words.launch(forced: nil, declared: ["zh-Hans", "en"], chosen: ["zh-Hans"]) == (.zhHans, false))
        #expect(Words.launch(forced: nil, declared: ["zh-Hans"], chosen: ["zh-Hans"]) == (.zhHans, false))
    }
    @Test func 环境变量优先_认不出的不算() {
        #expect(Words.launch(forced: "en", declared: [], chosen: []) == (.en, false))
        #expect(Words.launch(forced: "zh-Hans", declared: ["zh-Hans", "en"], chosen: ["en"]) == (.zhHans, false))
        #expect(Words.launch(forced: "long", declared: ["zh-Hans", "en"], chosen: ["en"]) == (.zhHans, true))
        #expect(Words.launch(forced: "ja", declared: ["zh-Hans", "en"], chosen: ["en"]) == (.en, false))
    }

    @Test func 地区跟用户_语言跟界面() {
        let japan = Locale(identifier: "en_JP@calendar=japanese"), chinese = Words.locale(.zhHans, from: japan), english = Words.locale(.en, from: Locale(identifier: "zh-Hans_JP"))
        #expect(Language(identifier: chinese.identifier) == .zhHans && chinese.region == .japan && chinese.calendar.identifier == .japanese)
        #expect(Language(identifier: english.identifier) == .en && english.region == .japan)
        #expect(Words.locale(.en, from: japan) == japan)                 // 本来就是这种语言时原样用
    }
    @Test func 换语言后小时制还是用户选的() {
        var parts = Locale.Components(identifier: "en_US")
        parts.hourCycle = .zeroToTwentyThree
        #expect(Words.locale(.zhHans, from: Locale(components: parts)).hourCycle == .zeroToTwentyThree)
        #expect(Words.locale(.zhHans, from: Locale(identifier: "en_US")).hourCycle == .oneToTwelve)
    }

    /// 启动参数和应用内选择都落在应用自己的域或参数域，全局域不变。
    @Test func 系统首选语言只读全局域() {
        let read = Words.systemLanguages(otherwise: []) { key, domain in
            key != "AppleLanguages" ? nil : domain == kCFPreferencesAnyApplication ? ["ja-JP", "en-JP"] : ["en"]
        }
        #expect(read == ["ja-JP", "en-JP"])
    }
    @Test func 全局域没写时用备用的() {
        #expect(Words.systemLanguages(otherwise: ["fr-FR"]) { _, _ in nil } == ["fr-FR"] && Words.systemLanguages(otherwise: ["fr-FR"]) { _, _ in [String]() } == ["fr-FR"])
    }
    @Test(arguments: [(["en-US", "zh-Hans-US"], Language.zhHans, Language.en, "Accessibility"), (["zh-Hans-CN", "en-CN"], .en, .zhHans, "辅助功能"),
                      (["ja-JP", "en-JP"], .zhHans, .zhHans, "辅助功能"), (["ja-JP"], .en, .en, "Accessibility")])
    func 系统设置里的名字跟系统语言(system: [String], interface: Language, expected: Language, text: String) {
        #expect(Words.systemLanguage(system, interface: interface) == expected)
        #expect(Words.systemText("辅助功能", in: .module, system: system, interface: interface) == text)
        let name = Words.systemName(system: system, interface: interface) { Words.text("辅助功能", in: .module, language: $0) }
        #expect(name.text == text && Set([name.text] + name.others) == ["辅助功能", "Accessibility"])
    }
}

/// 下面三组各在一种进程里跑：`POPDO_LANGUAGE` 不设、设 `en`、设 `long`。
@Suite(.enabled(if: isChinese)) struct 默认是中文 {
    @Test func 取到的就是代码里的字() {
        #expect(tr("区域截图") == "区域截图" && tr("共 \(1) 项") == "共 1 项")
        #expect(tr(key: .init("words.off", defaultValue: "关闭")) == "关闭")
    }
    @Test func 名字与别名另带英文() {
        #expect(name("区域截图").text == "区域截图" && name("区域截图").others == ["Capture Area"])
        #expect(synonyms("截屏、抓图、框选").words == ["截屏", "抓图", "框选"] && synonyms("截屏、抓图、框选").others == ["screen grab", "snapshot"])
    }
}
@Suite(.enabled(if: Words.language == .en)) struct 英文进程 {
    @Test func 取到的是英文() {
        #expect(tr("区域截图") == "Capture Area" && tr("删除「\("甲")」") == "Delete “甲”")
        #expect(tr("共 \(1) 项") == "1 item" && tr("共 \(1234) 项") == "1,234 items")
        #expect(tr(key: .init("words.off", defaultValue: "关闭")) == "Off" && tr("还没译") == "还没译")
        #expect(Language(identifier: Words.locale.identifier) == .en)
    }
    @Test func 名字与别名另带中文() {
        #expect(name("区域截图").text == "Capture Area" && name("区域截图").others == ["区域截图"])
        #expect(synonyms("截屏、抓图、框选").words == ["screen grab", "snapshot"] && synonyms("截屏、抓图、框选").others == ["截屏", "抓图", "框选"])
    }
    /// 系统是中文的电脑上，这一条能认出 `systemName` 被写成了 `tr`。
    @Test func 系统设置里的名字不跟界面语言() {
        let system = Words.systemLanguage(Words.systemLanguages, interface: .en)
        #expect(systemName("辅助功能") == (system == .zhHans ? "辅助功能" : "Accessibility"))
    }
}
@Suite(.enabled(if: Words.isLong)) struct 拉长版进程 {
    @Test func 五个写法都带方括号() {
        #expect(tr("区域截图") == "［区域截图区域截图］" && tr("共 \(2) 项") == "［共 2 项共 2 项］")
        #expect(tr(key: .init("words.off", defaultValue: "关闭")) == "［关闭关闭］")
        #expect(name("区域截图").text == "［区域截图区域截图］" && name("区域截图").others == ["Capture Area"])
        #expect(synonyms("截屏、抓图、框选").words.first == "［截屏截屏］")
        #expect(systemName("辅助功能").hasPrefix("［") && systemName("辅助功能").hasSuffix("］"))
    }
}
