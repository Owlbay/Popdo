import Foundation
@testable import SearchCommon
import Testing
import Words

/// 不认界面语言的那一半：中英两种界面下都要过。英文的照 `Verification/Languages/README.md` 设 `POPDO_LANGUAGE=en` 再跑一遍。
@Suite struct 两种语言 {
    private static let types: [(FileType, [String])] = [
        (.image, ["图片", "照片", "图像", "image", "images", "photo", "photos", "picture", "pictures"]), (.movie, ["影片", "视频", "录像", "movie", "movies", "video", "videos"]),
        (.audio, ["音频", "音乐", "录音", "audio", "music", "recording", "recordings"]), (.document, ["文稿", "文档", "document", "documents", "doc", "docs"]),
        (.archive, ["压缩包", "压缩文件", "archive", "archives"]), (.code, ["代码", "源码", "code", "source"]),
    ]
    private static let periods: [(FilePeriod, [String])] = [
        (.today, ["今天", "today"]), (.yesterday, ["昨天", "yesterday"]), (.dayBefore, ["前天", "daybefore", "daybeforeyesterday", "2daysago"]), (.sevenDays, ["最近7天", "7天", "7d", "7days", "last7days"]),
        (.week, ["本周", "week", "thisweek"]), (.lastWeek, ["上周", "lastweek"]), (.month, ["本月", "month", "thismonth"]), (.year, ["今年", "year", "thisyear"]),
    ]
    @Test(arguments: types) func 种类的每种写法都认(_ type: FileType, _ words: [String]) {
        for key in ["种类", "kind"] { for word in words + words.map(\.localizedUppercase) { #expect(FileQuery.parse("\(key):\(word)").types == [type], "\(key):\(word)") } }
    }
    @Test(arguments: periods) func 时间的每种写法都认(_ period: FilePeriod, _ words: [String]) {
        for key in ["改于", "dm"] { for word in words + words.map(\.localizedUppercase) { #expect(FileQuery.parse("\(key):\(word)").periods == [period], "\(key):\(word)") } }
    }
    @Test func 大小的两种写法都认() {
        for key in ["大小", "size"] { #expect(FileQuery.parse("\(key):>1mb").sizes == [FileSize(.more, 1_000_000)], "\(key)") }
    }
    @Test func 种类与时间没有漏掉的() { #expect(Self.types.map(\.0).count == FileType.allCases.count && Self.periods.map(\.0).count == FilePeriod.allCases.count) }
    /// 界面上写着什么，照着打就认得；空格是分词用的，连着写。
    @Test func 各种语言界面上的名称都能当写法() {
        #expect(FileType.allCases.allSatisfy { FileQuery.parse("kind:\($0.title)").types == [$0] })
        #expect(FilePeriod.allCases.allSatisfy { FileQuery.parse("dm:\($0.title.filter { !$0.isWhitespace })").periods == [$0] })
    }

    @Test func 几个名称连着写_中文挨着_英文用列举() {
        #expect(QuotedNames.text([]) == "" && !QuotedNames.text(["甲"]).contains("乙"))
        #expect(QuotedNames.text(["甲", "乙", "丙"]) == (Words.language == .zhHans ? "「甲」「乙」「丙」" : "“甲”, “乙”, and “丙”"))
    }
    @Test func 自带文件夹存着的名称_换了语言照现在的写_自己起的不动() {
        let home = URL.homeDirectory.path, desktop = home + "/Desktop"
        for saved in ["桌面", "Desktop"] { #expect(SavedPlace(VolumeSpot(volume: "v", relative: "d"), path: desktop, name: saved).title == FolderNames.home["Desktop"]) }
        #expect(SavedPlace(VolumeSpot(volume: "v", relative: "d"), path: desktop, name: "杂物").title == "杂物")
        #expect(FolderNames.others("桌面", at: desktop) == ["桌面"] && FolderNames.others("Desktop", at: desktop) == ["桌面"] && FolderNames.others("杂物", at: desktop) == ["杂物", "桌面"])
        #expect(FolderNames.others("Desktop", at: "/资料/Desktop").isEmpty)   // 只有家目录里的才是自带的
        #expect(FolderNames.aliases["Pictures"]?.contains("图片") == true)
    }
}
