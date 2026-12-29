import Foundation
import Testing
@testable import Words

@Suite struct 格式 {
    /// 系统为日文、界面为中文时得到的地区。
    private let japan = Words.locale(.zhHans, from: Locale(identifier: "ja_JP")), english = Words.locale(.en, from: Locale(identifier: "ja_JP"))

    @Test func 界面中文地区日本时_大小是中文写法() {
        #expect([0, 10, 3000, 18_400_000].map { Words.size($0, locale: japan) } == ["0 KB", "10字节", "3 KB", "18.4 MB"])
        #expect([0, 10, 3000].map { Words.size($0, locale: english) } == ["Zero KB", "10 bytes", "3 KB"] && Words.size(UInt64(5_300_000_000), locale: english) == "5.3 GB")
    }
    @Test func 界面中文地区日本时_日期是中文写法() {
        var style = Date.FormatStyle(date: .abbreviated, time: .shortened)
        style.calendar = Calendar(identifier: .gregorian); style.timeZone = .gmt
        let day = Date(timeIntervalSince1970: 1_748_500_000)
        #expect(Words.date(day, style, locale: japan) == "2025年5月29日 6:26" && Words.date(day, style, locale: english) == "May 29, 2025 at 6:26")
    }
    @Test func 中文列表是顿号到底_与现有句子一样() {
        #expect(Words.list(["录音", "分块", "字幕"], locale: japan) == "录音、分块、字幕" && Words.list(["录音"], locale: japan) == "录音" && Words.list([], locale: japan).isEmpty)
        #expect(Words.list(["Audio", "Chunks", "Captions"], locale: english) == "Audio, Chunks, and Captions" && Words.list(["Audio", "Chunks"], locale: english) == "Audio and Chunks")
    }
    @Test func 名字拼进中文句子_与西文之间空一格() {
        #expect(["OCR", "翻译", ""].map(\.spaced) == ["OCR ", "翻译", ""] && ["OCR", "截图 OCR"].map(\.spacedBefore) == [" OCR", "截图 OCR"] && "OCR".spacedInside == " OCR ")
        #expect(Words.either(["翻译", "OCR"]) == "翻译或 OCR" && Words.either(["OCR", "翻译"]) == "OCR 或翻译" && Words.either(["OCR"]) == "OCR" && Words.either([]).isEmpty)
    }
    @Test func 时长只到整秒_满一小时才写小时() {
        for locale in [japan, english] { #expect([0, 5.9, 134, 3599.99, 3600, 36_061].map { Words.clock(.seconds($0), locale: locale) } == ["00:00", "00:05", "02:14", "59:59", "1:00:00", "10:01:01"]) }
    }

    private func sorted(_ names: [String], _ locale: Locale) -> [String] { names.sorted { Words.compare($0, $1, locale: locale) == .orderedAscending } }
    @Test func 界面中文地区日本时_按拼音排_认数字() {
        #expect(sorted(["中文", "日语", "英语", "法语", "德语", "阿拉伯语"], japan) == ["阿拉伯语", "德语", "法语", "日语", "英语", "中文"])
        #expect(sorted(["文件10", "文件2", "备忘录"], japan) == ["备忘录", "文件2", "文件10"])
        #expect(sorted(["b10", "Ｂ2", "a1", "A3"], english) == ["a1", "A3", "Ｂ2", "b10"])
    }
    @Test func 只差大小写的次序固定() {
        #expect(sorted(["Notes", "notes"], japan) == sorted(["notes", "Notes"], japan) && Words.compare("甲", "甲", locale: japan) == .orderedSame)
    }
}
