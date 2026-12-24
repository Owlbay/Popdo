import Testing
import TranslateCommon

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
    @Test("名称固定用中文，系统首选语言排最前") func namesAndOrder() {
        #expect(["en", "zh-Hans", "zh-Hant", "ja"].map(Languages.name) == ["英语", "简体中文", "繁体中文", "日语"])
        let sorted = Languages.sorted(Languages.all, system: "ja")
        #expect(sorted.first == "ja")
        #expect(Set(sorted) == Set(Languages.all) && sorted.count == Languages.all.count)
        // 表里每一项都已经是规整过的写法，否则选中的打不上勾。
        #expect(Languages.all.map(Languages.normalized) == Languages.all)
    }
    @Test("按换行拆段，空行与只有空白的行不算") func segments() {
        #expect(Segments.split("甲\n\n  \n乙\r\n丙") == ["甲", "乙", "丙"])
        #expect(Segments.split(" \n\t").isEmpty)
    }
}
