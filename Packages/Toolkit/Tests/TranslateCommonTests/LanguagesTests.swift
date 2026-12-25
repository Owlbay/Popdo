import Testing
@testable import TranslateCommon
@testable import Words

@Suite struct LanguagesTests {
    @Test("语言编号只留语言与文字，中文总写明简繁", arguments: [
        ("zh-Hans-CN", "zh-Hans"), ("zh-CN", "zh-Hans"), ("zh", "zh-Hans"), ("zh-TW", "zh-Hant"), ("zh-HK", "zh-Hant"), ("zh-Hant-TW", "zh-Hant"),
        ("en-GB", "en"), ("en", "en"), ("pt-BR", "pt"), ("ja-JP", "ja"), ("sr-Latn-RS", "sr-Latn"), ("sr", "sr"),
    ]) func normalizes(_ raw: String, _ id: String) { #expect(Languages.normalized(raw) == id) }

    @Test("「译成」默认取系统首选语言的第一项") func systemLanguage() {
        #expect(Languages.system(["ja-JP", "en-US"]) == "ja")
        #expect(Languages.system(["zh-Hans-CN"]) == "zh-Hans")
        #expect(Languages.system([]) == "zh-Hans")
    }
    @Test("界面选了英文、系统首选日文时，「译成」默认仍是日文") func systemLanguageIgnoresInterface() {
        // 应用里选的语言只写在应用自己的域。
        let system = Words.systemLanguages(otherwise: []) { _, domain in domain == kCFPreferencesAnyApplication ? ["ja-JP", "en-JP"] : ["en"] }
        #expect(Languages.system(system) == "ja" && Languages.system() == Languages.system(Words.systemLanguages))
    }
    @Test("显示的名称跟界面语言，写进模型指令的固定中文") func names() {
        let ids = ["en", "zh-Hans", "zh-Hant", "ja"], chinese = ["英语", "简体中文", "繁体中文", "日语"], english = ["English", "Chinese, Simplified", "Chinese, Traditional", "Japanese"]
        #expect(ids.map { Languages.name($0, in: Locale(identifier: "zh-Hans_JP")) } == chinese && ids.map { Languages.name($0, in: Locale(identifier: "en_JP")) } == english)
        #expect(ids.map(Languages.name) == (Words.language == .en ? english : chinese))
        #expect(ids.map(Languages.promptName) == chinese)
    }
    @Test("系统首选语言排最前，其余按界面语言的名称排") func order() {
        #expect(Languages.sorted(["zh-Hans", "ja", "en", "fr", "de", "ar"], system: "ja", locale: Locale(identifier: "zh-Hans_JP")) == ["ja", "ar", "de", "fr", "zh-Hans", "en"])
        #expect(Languages.sorted(["zh-Hans", "ja", "en", "fr", "de", "ar"], system: "ja", locale: Locale(identifier: "en_JP")) == ["ja", "ar", "zh-Hans", "en", "fr", "de"])
        let sorted = Languages.sorted(Languages.all, system: "ja")
        #expect(sorted.first == "ja")
        #expect(Set(sorted) == Set(Languages.all) && sorted.count == Languages.all.count)
        // 表里每一项都已经是规整过的写法，否则选中的打不上勾。
        #expect(Languages.all.map(Languages.normalized) == Languages.all)
    }
    @Test("换成那种写法还是原样，才算简繁同形", arguments: [
        ("你好", true, true), ("完成 404", true, true), ("滑鼠", true, true), ("开启", true, false), ("開啟", false, true), ("皇后", true, true), ("登录失败，請重試", false, false),
    ]) func scripts(_ text: String, _ simplified: Bool, _ traditional: Bool) {
        #expect(Languages.reads(text, as: "zh-Hans") == simplified && Languages.reads(text, as: "zh-Hant") == traditional)
    }
    @Test("只有每一段都是目标语言才算；混排时不说是目标语言，单独一门别的语言照实说", arguments: [
        (["Login failed: incorrect password"], "en", "en", true), (["Login failed: incorrect password"], "zh-Hans", "en", false),
        (["The quick brown fox jumps over the lazy dog and runs away", "今天天气很好"], "en", nil, false), (["完成"], "zh-Hant", "zh-Hant", true),
        (["開啟"], "zh-Hans", "zh-Hant", false), (["Password"], "en", nil, false), (["你好"], "en", nil, false),
    ] as [([String], LanguageID, LanguageID?, Bool)]) func recognizes(_ segments: [String], _ target: LanguageID, _ detected: LanguageID?, _ isSame: Bool) {
        let result = Languages.recognize(segments, to: target)
        #expect(result.detected == detected && result.isSame == isSame)
    }
    @Test("按换行拆段，空行与只有空白的行不算") func segments() {
        #expect(Segments.split("甲\n\n  \n乙\r\n丙") == ["甲", "乙", "丙"])
        #expect(Segments.split(" \n\t").isEmpty)
    }
}
