import Contracts
import Foundation
@testable import SearchCommon
import Testing
import UniformTypeIdentifiers

@Suite struct 查询语法 {
    /// 例子写成「词|目录|后缀|排除」。
    private func shape(_ query: FileQuery) -> String {
        [query.words, query.folders, query.extensions, query.excluded].map { $0.joined(separator: ",") }.joined(separator: "|")
    }
    @Test func 只写条件才照时间排_写了词_只有线索_在文件夹里的都不算() {
        for text in ["种类:图片", "改于:今天 大小:>1mb", "*.pdf", "种类:图片 -草稿", "合同/种类:图片"] { #expect(FileQuery.parse(text).isByTime, "\(text)") }
        for text in ["", "图", "图 种类:图片", "\"图\" 种类:图片", "合同/", "合同/ -草稿", "-草稿", "/资料/ 种类:图片"] { #expect(!FileQuery.parse(text).isByTime, "\(text)") }
        let old = Date(timeIntervalSince1970: 1), new = Date(timeIntervalSince1970: 2)
        #expect(FileQuery.isNewer(new, than: old, names: ("长长的", "短")) == true && FileQuery.isNewer(nil, than: old, names: ("短", "长长的")) == false && FileQuery.isNewer(old, than: nil, names: ("", "")) == true)
        #expect(FileQuery.isNewer(old, than: old, names: ("图9", "图10")) == true && FileQuery.isNewer(nil, than: nil, names: ("乙", "甲")) == ("乙" < "甲") && FileQuery.isNewer(old, than: old, names: ("图", "图")) == nil)
    }
    @Test func 语法表逐行() {
        let table = [
            ("合同/报价 ext:pdf -草稿", "报价|合同|pdf|草稿"),
            ("报价 二期", "报价,二期|||"), ("甲/乙/词", "词|甲,乙||"), ("甲/乙/", "|甲,乙||"), ("/甲//乙", "乙|||"), ("~/文稿/报价", "报价|||"),
            ("ext:.PDF", "||pdf|"), ("ext：pdf", "||pdf|"), ("ext:pdf ext:tar.gz", "||pdf,tar.gz|"), ("合同/ext:pdf", "|合同|pdf|"),
            ("ext:", "ext:|||"), ("ext:.", "ext:.|||"), ("-", "-|||"), ("报价 -", "报价,-|||"), ("报价-定稿", "报价-定稿|||"),
            ("－草稿", "|||草稿"), ("合同/-草稿", "|合同||草稿"), ("-甲/乙", "|||甲/乙"),
            ("https://a.com/b", "https://a.com/b|||"), ("  ", "|||"), ("", "|||"),
        ]
        for (text, expected) in table { #expect(shape(.parse(text)) == expected, "\(text)") }
    }
    @Test func 写完整的条件才提成标签_其余留在文字里() throws {
        func lift(_ text: String) -> String? { FileQuery.lift(text).map { "\($0.tokens.map(\.value).joined(separator: ","))|\($0.rest)" } }
        let table: [(String, String?)] = [
            ("合同/", "dir:合同|"), ("合同/报价", "dir:合同|报价"), ("甲/乙/词 丙", "dir:甲,dir:乙|词 丙"),
            ("报价 ext:pdf", nil), ("报价 ext:pdf ", "ext:pdf|报价 "), ("合同/报价 ext:PDF -草稿", "dir:合同,ext:pdf|报价 -草稿"),
            ("ext: ", nil), ("-草稿 ", nil), ("- ", nil), ("-甲/乙", nil), ("报价 单", nil), ("/报价", "at:/|报价"), ("https://a.com/b ", nil), ("", nil),
        ]
        for (text, expected) in table { #expect(lift(text) == expected, "\(text)") }
        let tokens = try #require(FileQuery.lift("合同/合同/ext:pdf ")).tokens
        #expect(tokens.map(\.title) == ["合同", "合同", "PDF"] && tokens.map(\.symbol) == ["folder", "folder", ""] && Set(tokens.map(\.id)).count == 3 && tokens.allSatisfy { $0.source == "files" })
    }
    /// 提不提成标签，要找的东西必须一样。
    @Test func 提成标签前后是同一个查询() {
        for text in ["合同/报价 ext:pdf -草稿", "甲/乙/ ext:pdf 词", "合同/-草稿 ", "合同/ext:pdf 报价", "ext:pdf,md 报价 ext:docx", "合同/\"2026/12 报告\" kind:image 大小:>1mb",
                     "~/Desktop/a ext:pdf -v2 ", "/甲//乙", "~/文稿/大小:>1mb 说明 dm:week 改于:今天"] {
            let lifted = FileQuery.lift(text)!
            #expect(FileQuery(SearchRequest(session: UUID(), text: lifted.rest, tokens: lifted.tokens)) == .parse(text), "\(text)")
        }
    }
    // MARK: 筛选

    /// 提出来的标签与剩下的文字；没有可提的是 nil。
    private static let filters: [(text: String, expected: String?)] = [
        // 写完整、写一半、值读不懂。
        ("ext:pdf,.DOCX ", "ext:pdf,ext:docx|"), ("*.pdf ", "ext:pdf|"), ("ext：pdf，docx ", "ext:pdf,ext:docx|"), ("*.pdf,*.tar.gz ", "ext:pdf,ext:tar.gz|"), ("ext:pdf, ", nil), ("*. ", nil), ("*.p*f ", nil), ("a*.pdf ", nil),
        ("种类:图片 ", "kind:image|"), ("kind:image ", "kind:image|"), ("Kind：影片 ", "kind:movie|"), ("kind:video ", "kind:movie|"), ("种类:图片", nil), ("种类: ", nil), ("种类:图 ", nil), ("种类:很好 ", nil),
        ("改于:本周 ", "dm:week|"), ("dm:week ", "dm:week|"), ("改于: ", nil), ("改于:本 ", nil), ("改于:去年 ", nil), ("改于:今天", nil),
        ("大小:>100mb ", "size:>100000000b|"), ("size:<=1.5GB ", "size:<=1500000000b|"), ("大小：＞＝１kb ", "size:>=1000b|"), ("大小:<0b ", "size:<0b|"),
        ("大小:> ", nil), ("大小:>100 ", nil), ("大小:100mb ", nil), ("大小:很大 ", nil), ("大小:>.mb ", nil), ("大小:>1.2.3mb ", nil), ("大小:>99999999999999tb ", nil), ("大小:>-1mb ", nil),
        // 引号里的斜杠、空格、筛选都是普通字；没写完时后面的都先不提。
        ("\"2026/12 报告\" ", nil), ("合同/\"2026/12 报告\"", "dir:合同|\"2026/12 报告\""), ("\"2026/12", nil), ("合同/\"2026/12 ext:pdf ", "dir:合同|\"2026/12 ext:pdf "), ("“2026/12 报告” 甲/", "dir:甲|“2026/12 报告” "), ("6\" 甲/乙", "dir:甲|6\" 乙"),
    ]
    @Test(arguments: filters.indices) func 筛选写完整才提_没写完与读不懂的当文字(_ index: Int) {
        let (text, expected) = Self.filters[index]
        #expect(FileQuery.lift(text).map { "\($0.tokens.map(\.value).joined(separator: ","))|\($0.rest)" } == expected, "\(text)")
        guard expected == nil, text.last == " ", !text.contains("报告") else { return }
        #expect(!FileQuery.parse(text).hasFilters && FileQuery.parse(text).words == [String(text.dropLast())], "\(text)")
    }
    @Test func 筛选的标签进文件夹时留着_另几种不留() throws {
        let tokens = try #require(FileQuery.lift("合同/ext:pdf 种类:代码 改于:昨天 大小:>=1.5gb ")).tokens
        #expect(tokens.map(\.isFilter) == [false, true, true, true, true] && tokens.map(\.title) == ["合同", "PDF", "代码", "昨天", ">=1.5 GB"] && tokens.allSatisfy { $0.trail == nil })
        #expect(FileToken.place(.init(root: nil, path: "/甲")).token.isFilter == false && FileToken.choosing(text: "ext:pdf").token.isFilter == false)
    }
    /// 叫法、提出来的标签、标签上写的。
    private static let spoken: [(text: String, value: String, title: String)] = [
        ("种类:照片", "kind:image", "图片"), ("种类:图像", "kind:image", "图片"), ("种类:视频", "kind:movie", "影片"), ("种类:录像", "kind:movie", "影片"), ("kind:video", "kind:movie", "影片"),
        ("种类:音乐", "kind:audio", "音频"), ("种类:录音", "kind:audio", "音频"), ("种类:文档", "kind:document", "文稿"), ("种类:压缩文件", "kind:archive", "压缩包"), ("种类:源码", "kind:code", "代码"),
        ("改于:前天", "dm:daybefore", "前天"), ("改于:上周", "dm:lastweek", "上周"), ("改于:最近7天", "dm:7d", "最近 7 天"), ("改于:7天", "dm:7d", "最近 7 天"), ("dm:7d", "dm:7d", "最近 7 天"),
        ("DM:7D", "dm:7d", "最近 7 天"), ("改于：最近７天", "dm:7d", "最近 7 天"),
    ]
    @Test(arguments: spoken.indices) func 日常叫法提成标签后写标准叫法(_ index: Int) throws {
        let (text, value, title) = Self.spoken[index], token = try #require(FileQuery.lift(text + " ")?.tokens.first)
        #expect(token.value == value && token.title == title && token.isFilter && FileToken(token)?.token.value == value)
        #expect(FileQuery.parse(text) == FileQuery(SearchRequest(session: UUID(), text: "", tokens: [token])))
    }
    @Test func 最近七天中间有空格的不认_照旧当普通文字() {
        #expect(FileQuery.lift("改于:最近 7 天 ") == nil && FileQuery.parse("改于:最近 7 天").words == ["改于:最近", "7", "天"] && !FileQuery.parse("改于:最近 7 天").hasFilters)
        for text in ["改于:最近", "改于:8天", "种类:相", "种类:压缩"] { #expect(FileQuery.lift(text + " ") == nil && FileQuery.parse(text).words == [text], "\(text)") }
    }
    @Test func 标签存的值都是小写() {
        for value in FilePeriod.allCases.map(\.rawValue) + FileType.allCases.map(\.rawValue) { #expect(value == value.lowercased()) }
    }
    @Test func 截图与截屏互相找得到_换字的一律算包含() {
        func level(_ text: String, _ name: String) -> Int? { FileMatcher(.parse(text)).level(Names.key(name)) }
        #expect(level("截图", "截图.png") == 0 && level("截图", "截图 1.png") == 1 && level("截图", "旧截图.png") == 3)
        #expect(level("截图", "截屏.png") == 3 && level("截图", "截屏2026-12-25.png") == 3 && level("截图", "旧截屏.png") == 3 && level("截图", "截取.png") == nil)
        #expect(level("截屏", "截屏.png") == 0 && level("截屏", "截图.png") == 3 && level("截屏2026", "截图2026-12.png") == 3 && level("2026 -截图/12", "2026 截屏:12.png") == nil && level("2026 -截图/12", "2026 截屏 12.png") == 1)
        #expect(level("截图 12", "截屏2026-12-25.png") == 3 && level("截图 报价", "截屏.png") == nil && level("jietu", "截屏.png") == nil)
        // 引号里的不换，排除的两种都去掉。
        #expect(level("\"截图\"", "截屏.png") == nil && level("\"截图\"", "截图.png") == 0)
        for text in ["2026 -截图", "2026 -截屏"] { #expect(level(text, "截图2026.png") == nil && level(text, "截屏2026.png") == nil && level(text, "2026.png") == 0, "\(text)") }
        #expect(FileQuery.spellings("报价") == ["报价"] && FileQuery.spellings("截图") == ["截图", "截屏"] && FileQuery.spellings("旧截屏1") == ["旧截屏1", "旧截图1"] && FileQuery.spellings("截图截屏") == ["截图截屏", "截屏截图"])
    }
    @Test func 整句原样比_不看拼音_两头的空格也算() {
        func level(_ text: String, _ name: String) -> Int? { FileMatcher(.parse(text)).level(Names.key(name)) }
        // 访达里的「/」在磁盘上是「:」；全角的斜杠照原样存。
        #expect(level("\"2026/12 报告\"", "2026:12 报告.md") == 0 && level("\"2026/12 报告\"", "旧 2026:12 报告.md") == 3 && level("\"2026/12 报告\"", "2026／12 报告.md") == 0 && level("\"2026／12\"", "2026:12 报告.md") == 1)
        #expect(level("\"会议：2026/12\"", "会议：2026:12 报告.md") == 1 && level("\"2026/12\"", "2026 12.md") == nil && level("\"2026:12\"", "2026／12.md") == nil)
        #expect(level("报告 -2026/12", "2026:12 报告.md") == nil && level("报告 -2026/12", "2026／12 报告.md") == nil && level("报告 -2026/12", "2026-12 报告.md") == 3)
        #expect(level("\"12 报告\"", "报告 12.md") == nil && level("12 报告", "报告 12.md") == 3)
        #expect(level("\"baogao\"", "报告.md") == nil && level("baogao", "报告.md") == 3 && level("\"报告\"", "报告.md") == 0)
        #expect(level("\"a -b\"", "a -b.md") == 0 && level("\" 报告\"", "报告.md") == nil && level("\" 报告\"", "旧 报告.md") == 3 && level("\"Ａ B\"", "a b.md") == 0)
        #expect(level("\"\"", "甲") == nil && level("\"甲", "甲") == nil && level("\"甲", "\"甲") == 0)
    }
    @Test func 引号只由同一种收尾_里面的另一种是普通字() {
        for (text, name) in [("\"关于“十四五”规划 通知\"", "关于“十四五”规划 通知.docx"), ("“关于\"十四五\"规划 通知”", "关于\"十四五\"规划 通知.docx"), ("＂他说\"好\" 了＂", "他说\"好\" 了.docx"), ("”打反了 的“", "打反了 的.docx")] {
            let query = FileQuery.parse(text)
            #expect(query.words == [String(text.dropFirst().dropLast())] && query.phrases.count == 1 && FileMatcher(query).level(Names.key(name)) == 0, "\(text)")
        }
        // 里面的斜杠与筛选也还在引号里；没收尾的后面都不提。
        #expect(FileQuery.lift("\"“甲”/乙 ext:pdf \" 丙/")?.tokens.map(\.value) == ["dir:丙"] && FileQuery.lift("\"“甲”/乙 ext:pdf ") == nil)
        #expect(FileQuery.lift("~/\"“甲”/乙\"").map { [$0.tokens[0].value, $0.rest] } == [place(Self.home), "\"“甲”/乙\""])
    }
    @Test func 种类照系统的文件类型认_只看名称() {
        let table: [(FileType, [String])] = [
            (.image, ["a.jpg", "a.HEIC", "a.png", "a.svg", "旧.照片.webp"]), (.movie, ["a.mp4", "a.mov"]), (.audio, ["a.mp3", "a.m4a", "a.wav"]),
            (.document, ["a.pdf", "a.docx", "a.pages", "a.xlsx", "a.pptx", "a.txt", "a.md", "a.csv", "a.rtf", "a.epub"]), (.archive, ["a.zip", "a.tar.gz", "a.dmg"]),
            (.code, ["a.swift", "a.c", "a.py", "a.js", "a.sh", "a.json", "a.yaml", "a.xml", "a.plist", "a.html", "a.css"]),
        ]
        for (type, names) in table { for name in names { #expect(FileType.of(name, .file) == type, "\(name)") } }
        for name in ["甲", "jpg", ".jpg", "a.", "a.没有这种"] { #expect(FileType.of(name, .file) == nil, "\(name)") }
        #expect(FileType.of("照片.jpg", .folder) == nil && FileType.of("照片.jpg", .link) == nil && FileType.of("说明.rtfd", .folder) == .document && FileType.of("图库.photoslibrary", .folder) == nil)
    }
    /// 系统搜索按类型的名目去要，要漏了就与索引不一致。
    @Test func 每一类的名目盖得住认出来的每个后缀() throws {
        for suffix in "jpg heic svg psd mp4 mov ts tsx mts mp3 wav pdf doc docx pages key numbers xlsx csv pptx odt rtf txt md epub html css zip gz 7z dmg jar pkg swift c h py js sh rb java php sql json yaml xml plist toml ini strings xcconfig patch storyboard gpx".split(separator: " ").map(String.init) {
            guard let type = FileType.of("a.\(suffix)", .file) else { continue }
            let own = try #require(UTType(filenameExtension: suffix))
            #expect(!Set([own.identifier] + own.supertypes.map(\.identifier)).isDisjoint(with: type.identifiers), "\(suffix)")
        }
    }
    @Test func 系统归不进任何一类的后缀查补充清单_系统认得的以系统为准() throws {
        let all = FileType.allCases.flatMap(\.extras)
        #expect(Set(all).count == all.count && all.allSatisfy { !$0.isEmpty && $0 == $0.lowercased() && !$0.contains(".") })
        #expect(Set(all).isDisjoint(with: ["v", "d", "r", "m", "el", "lock", "mts", "exs"]))
        for type in FileType.allCases {
            for suffix in type.extras {
                let found = FileType.of("a.\(suffix)", .file), own = try #require(UTType(filenameExtension: suffix))
                // 装了登记它的应用，可以归到别的类，但不能哪一类都不是。
                #expect(found == type || own.isDeclared && found != nil, "\(suffix)：\(String(describing: found))")
                #expect(FileType.of("A.\(suffix.uppercased())", .file) == found && FileType.of("a.\(suffix)", .link) == nil, "\(suffix)")
                #expect(!Set([own.identifier] + own.supertypes.map(\.identifier)).isDisjoint(with: type.identifiers), "\(suffix)")
            }
        }
        // 登记了却不属于哪一类的也查清单；`.ts` 有应用登记成源码时算代码，否则是影片。
        #expect(FileType.of("a.ipa", .file) == .archive)
        let source = try #require(UTType("public.source-code")), isSource = UTType.types(tag: "ts", tagClass: .filenameExtension, conformingTo: nil).contains { $0.conforms(to: source) }
        for (suffix, type) in [("jpg", .image), ("svg", .image), ("docx", .document), ("html", .code), ("ts", isSource ? .code : .movie), ("pdf", .document), ("zip", .archive)] as [(String, FileType)] {
            #expect(FileType.of("a.\(suffix)", .file) == type, "\(suffix)")
        }
        for name in ["Dockerfile", ".gitignore", ".env", "a.lock"] { #expect(FileType.of(name, .file) == nil, "\(name)") }
        #expect(FileType.of("main.go", .folder) == nil && FileType.of("稿.sketch", .folder) == nil)
    }
    @Test func 日期照用户的日历与时区() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "Asia/Shanghai")); calendar.firstWeekday = 2
        func date(_ text: String) throws -> Date { try Date(text + "+08:00", strategy: .iso8601) }
        let now = try date("2026-03-01T00:30:00")   // 周日，刚过零点
        let table: [(FilePeriod, String, String)] = [(.today, "2026-03-01", "2026-03-02"), (.yesterday, "2026-02-28", "2026-03-01"), (.week, "2026-02-23", "2026-03-02"), (.month, "2026-03-01", "2026-04-01"), (.year, "2026-01-01", "2027-01-01")]
        for (period, start, end) in table { #expect(try period.range(now, calendar) == date(start + "T00:00:00")..<date(end + "T00:00:00"), "\(period)") }
        let more: [(FilePeriod, String, String)] = [(.dayBefore, "2026-02-27", "2026-02-28"), (.lastWeek, "2026-02-16", "2026-02-23")]
        for (period, start, end) in more { #expect(try period.range(now, calendar) == date(start + "T00:00:00")..<date(end + "T00:00:00"), "\(period)") }
        #expect(try FilePeriod.sevenDays.range(now, calendar) == date("2026-02-23T00:00:00")..<now)
        calendar.firstWeekday = 1
        #expect(try FilePeriod.lastWeek.range(now, calendar) == date("2026-02-22T00:00:00")..<date("2026-03-01T00:00:00"))
        #expect(try FilePeriod.week.range(now, calendar).lowerBound == date("2026-03-01T00:00:00"))
        calendar.timeZone = try #require(TimeZone(identifier: "UTC"))
        #expect(try FilePeriod.today.range(now, calendar).lowerBound == date("2026-02-28T08:00:00"))
        let matcher = FileMatcher(.parse("改于:昨天"), now: now, calendar: calendar)
        #expect(try matcher.passes("a", .file, modified: date("2026-02-28T07:59:59"), size: 1) && !matcher.passes("a", .file, modified: date("2026-02-28T08:00:00"), size: 1) && !matcher.passes("a", .file, modified: nil, size: 1))
    }
    /// 纽约 2026 年 3 月 8 日只有 23 小时，11 月 1 日有 25 小时。
    @Test func 夏令时那几天_起止仍是当地的零点() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "America/New_York")); calendar.firstWeekday = 1
        func date(_ text: String) throws -> Date { try Date(text, strategy: .iso8601) }
        let spring = try date("2026-03-10T00:30:00-04:00"), autumn = try date("2026-11-03T23:30:00-05:00")
        #expect(try FilePeriod.dayBefore.range(spring, calendar) == date("2026-03-08T00:00:00-05:00")..<date("2026-03-09T00:00:00-04:00"))
        #expect(try FilePeriod.sevenDays.range(spring, calendar) == date("2026-03-04T00:00:00-05:00")..<spring)
        #expect(try FilePeriod.lastWeek.range(date("2026-03-15T00:30:00-04:00"), calendar) == date("2026-03-08T00:00:00-05:00")..<date("2026-03-15T00:00:00-04:00"))
        #expect(try FilePeriod.dayBefore.range(autumn, calendar) == date("2026-11-01T00:00:00-04:00")..<date("2026-11-02T00:00:00-05:00"))
        #expect(try FilePeriod.sevenDays.range(autumn, calendar) == date("2026-10-28T00:00:00-04:00")..<autumn)
    }
    @Test func 大小照十进制_文件夹与链接没有大小_几个条件要都满足() {
        func passes(_ text: String, _ size: Int64?, _ kind: FileHit.Kind = .file) -> Bool { FileMatcher(.parse(text)).passes("a", kind, modified: nil, size: size) }
        #expect(!passes("大小:>1mb", 1_000_000) && passes("大小:>1mb", 1_000_001) && passes("大小:>=1mb", 1_000_000) && passes("大小:<=1mb", 1_000_000) && !passes("大小:<1mb", 1_000_000))
        #expect(passes("大小:>1kb 大小:<1mb", 5000) && !passes("大小:>1kb 大小:<1mb", 1) && !passes("大小:>1kb 大小:<1mb", 5_000_000))
        #expect(!passes("大小:<1mb", 0, .folder) && !passes("大小:<1mb", 9, .link) && !passes("大小:<1mb", nil))
    }
    @Test func 只写筛选也能找_后缀与种类各取其一() {
        for text in ["*.pdf", "种类:图片", "改于:今天", "大小:>1mb"] { let query = FileQuery.parse(text); #expect(query.isSearchable && query.hasFilters && !query.isPlain && query.words.isEmpty, "\(text)") }
        func level(_ text: String, _ name: String, _ kind: FileHit.Kind = .file) -> Int? { FileMatcher(.parse(text)).level(name, Names.key(name), kind, modified: nil, size: 1, isHere: true) }
        #expect(level("ext:pdf,docx", "a.docx") == 3 && level("ext:pdf,docx", "a.txt") == nil && level("*.pdf 报价", "报价.pdf") == 0)
        #expect(level("种类:图片 种类:音频", "a.mp3") == 3 && level("种类:图片 种类:音频", "a.pdf") == nil && level("种类:图片 a -b", "ab.png") == nil)
    }
    @Test func 类别只给一类_包归文件() {
        func query(_ category: SearchCategory?) -> FileQuery { FileQuery(SearchRequest(session: UUID(), text: "报价", category: category)) }
        func isIn(_ category: SearchCategory?, _ name: String, _ kind: FileHit.Kind) -> Bool { FileMatcher(query(category)).level(name, Names.key(name), kind, modified: nil, size: nil, isHere: false) != nil }
        #expect(isIn(.folders, "报价", .folder) && !isIn(.folders, "报价.rtfd", .folder) && !isIn(.folders, "报价", .file) && !isIn(.folders, "报价", .link))
        #expect(!isIn(.files, "报价", .folder) && isIn(.files, "报价.rtfd", .folder) && isIn(.files, "报价", .file) && isIn(.files, "报价", .link) && isIn(nil, "报价", .folder) && isIn(nil, "报价", .file))
        #expect(query(.folders).onlyFolders && query(.apps).category == nil && query(.folders) == FileQuery(words: ["报价"], onlyFolders: true))
    }

    // MARK: 路径

    private static let home = URL.homeDirectory.path
    /// 像面板那样一次给一段：位置换成新的，筛选留着加。
    private func type(_ pieces: [String], from start: String? = nil) -> (place: SearchToken?, filters: [SearchToken], rest: String) {
        var place = start.map { FileToken.place(.init(root: nil, path: $0)).token }, filters: [SearchToken] = [], text = ""
        for piece in pieces {
            text += piece
            guard let lifted = FileQuery.lift(text, at: place) else { continue }
            place = lifted.tokens.last { $0.trail != nil } ?? place
            filters += lifted.tokens.filter(\.isFilter)
            text = lifted.rest
        }
        return (place, filters, text)
    }
    private func query(_ typed: (place: SearchToken?, filters: [SearchToken], rest: String)) -> FileQuery {
        FileQuery(SearchRequest(session: UUID(), text: typed.rest, tokens: (typed.place.map { [$0] } ?? []) + typed.filters))
    }
    private func place(_ path: String) -> String { "at:" + path }

    private static let paths: [(text: String, folder: String, rest: String)] = [
        ("~/Desktop/报价", home + "/Desktop", "报价"), ("~/Desktop/", home + "/Desktop", ""), ("~/Desktop", home, "Desktop"), ("~/", home, ""), ("/", "/", ""), ("/报价", "/", "报价"), ("/甲//乙", "/甲", "乙"),
        ("~/我的 文件/a -v2.txt", home + "/我的 文件", "a -v2.txt"), ("~/文稿/合同/", home + "/文稿/合同", ""), ("/Volumes/归档 盘/2026/a", "/Volumes/归档 盘/2026", "a"), ("//a///b/", "/a/b", ""),
        ("~/Desktop/他说\"好\".txt", home + "/Desktop", "他说\"好\".txt"), ("~/Desktop/\"旧\" 报价.txt", home + "/Desktop", "\"旧\" 报价.txt"), ("~/Desktop/\"2026/12 报告\"", home + "/Desktop", "\"2026/12 报告\""),
        ("~/Desktop/大小:>1mb.txt", home + "/Desktop", "大小:>1mb.txt"), ("~/a -b/ext:x/c", home + "/a -b/ext:x", "c"),
    ]
    @Test(arguments: paths.indices) func 逐字打与整段粘贴是同一个位置_同一段剩余(_ index: Int) {
        let (text, folder, rest) = Self.paths[index]
        let pasted = type([text]), typed = type(text.map(String.init))
        for one in [pasted, typed] { #expect(one.place?.value == "at:" + folder && one.rest == rest && one.filters.isEmpty, "\(text)") }
        #expect(query(pasted) == query(typed) && query(typed) == .parse(text) && query(typed).literals == (rest.isEmpty ? [] : [rest]), "\(text)")
    }
    @Test func 随便什么字拼起来_逐字打与整段粘贴都一样_提不提标签也一样() {
        var random = SystemRandomNumberGenerator()
        for _ in 0..<3000 {
            let text = "~/" + (0..<Int.random(in: 0...12, using: &random)).map { _ in ["甲", "a", "/", "/", " ", "\"", "-", "“", "”", "."].randomElement(using: &random)! }.joined()
            let pasted = type([text]), typed = type(text.map(String.init))
            #expect(pasted.place?.value == typed.place?.value && pasted.rest == typed.rest && query(typed) == .parse(text), "\(text)")
            let mixed = (0..<8).map { _ in ["甲", "/", " ", "\"", "-", "ext:pdf", "种类:图片 ", "大小:>1mb ", "~/", "／"].randomElement(using: &random)! }.joined()
            #expect(query(type([mixed])) == .parse(mixed) || type([mixed]).place == nil, "\(mixed)")
        }
    }
    @Test func 已经在文件夹里_绝对路径换掉_单独的斜杠吃掉_其余往下走() throws {
        let documents = Self.home + "/Documents"
        for pieces in [["~/Desktop/报价"], "~/Desktop/报价".map(String.init)] { let typed = type(pieces, from: documents); #expect(typed.place?.value == place(Self.home + "/Desktop") && typed.rest == "报价") }
        let table: [(String, String, String)] = [("/甲/乙", "/甲", "乙"), ("/报价", "/", "报价"), ("合同 旧/报价", documents + "/合同 旧", "报价"), ("合同//2026/", documents + "/合同/2026", ""), ("-甲/乙", documents + "/-甲", "乙"), ("\"a/b\" 甲", documents, "\"a/b\" 甲"), ("\"a/b", documents, "\"a/b"), ("a/\"b/c\"", documents + "/a", "\"b/c\"")]
        for (text, folder, rest) in table { let typed = type([text], from: documents); #expect(typed.place?.value == place(folder) && typed.rest == rest, "\(text)") }
        for (text, folder, rest) in table.dropFirst(2) { let typed = type(text.map(String.init), from: documents); #expect(typed.place?.value == place(folder) && typed.rest == rest, "\(text)") }
        // 吃掉时放回来的就是给的那一个，面板据此不重查。
        let here = FileToken.place(.init(root: nil, path: documents)).token, eaten = try #require(FileQuery.lift("/", at: here))
        #expect(eaten.tokens == [here] && eaten.rest == "")
        #expect(FileQuery.lift("报价", at: here) == nil && FileQuery.lift("报价 -旧 ", at: here) == nil)
        let filtered = try #require(FileQuery.lift("报价 ext:pdf ", at: here))
        #expect(filtered.tokens.map(\.value) == ["ext:pdf"] && filtered.rest == "报价 ")
        // 别的来源的位置、旧写法的位置不往下拼。
        #expect(FileQuery.lift("合同/", at: SearchToken(id: "1", source: "别的", title: "", symbol: "", value: "at:/甲", trail: []))?.tokens.map(\.value) == ["dir:合同"])
    }
    @Test func 路径从个人或盘名写起_显示名保留原字() throws {
        func chain(_ text: String) throws -> [String] { let last = try #require(FileQuery.lift(text)?.tokens.first); return try (#require(last.trail) + [last]).map { "\($0.title)=\($0.value.dropFirst(3))" } }
        let home = Self.home
        #expect(try chain("~/") == ["个人=\(home)"] && chain("/") == ["/=/"] && chain("/Volumes/归档盘/") == ["归档盘=/Volumes/归档盘"])
        #expect(try chain("~/Desktop/合同/") == ["个人=\(home)", "桌面=\(home)/Desktop", "合同=\(home)/Desktop/合同"] && chain("~/文稿/") == ["个人=\(home)", "文稿=\(home)/文稿"])
        #expect(try chain("/Volumes/归档盘/a/b/") == ["归档盘=/Volumes/归档盘", "a=/Volumes/归档盘/a", "b=/Volumes/归档盘/a/b"] && chain("/usr/local/") == ["/=/", "usr=/usr", "local=/usr/local"] && chain("/Volumes/") == ["/=/", "Volumes=/Volumes"])
        let token = try #require(FileQuery.lift("~/甲/乙/")?.tokens.first)
        #expect(token.trail?.allSatisfy { $0.trail == nil && !$0.isFilter } == true && Set((token.trail! + [token]).map(\.id)).count == 3)
        #expect(FolderNames.text("\(home)/Desktop/合同") == "个人 / 桌面 / 合同" && FolderNames.text("/Volumes/盘/a") == "盘 / a" && FolderNames.text("/usr/local") == "usr / local" && FolderNames.text("/") == "/" && FolderNames.text(home) == "个人")
    }
    /// 上面三层（资源库、Mobile Documents）是系统的安排，访达里看不到。
    @Test func iCloud云盘从它自己写起_名称像的与别的应用的照旧() throws {
        let apps = "\(Self.home)/Library/Mobile Documents", cloud = "\(apps)/com~apple~CloudDocs", above = "个人 / 资源库 / Mobile Documents"
        for (path, text) in [(cloud, "iCloud 云盘"), ("\(cloud)/合同/2026", "iCloud 云盘 / 合同 / 2026"), ("\(cloud)/Desktop", "iCloud 云盘 / Desktop"),
                             (apps, above), ("\(cloud)2/合同", "\(above) / com~apple~CloudDocs2 / 合同"), ("\(apps)/iCloud~md~别家/甲", "\(above) / iCloud~md~别家 / 甲"), ("\(Self.home)/com~apple~CloudDocs", "个人 / com~apple~CloudDocs")] {
            #expect(FolderNames.text(path) == text)
        }
        #expect(FolderNames.steps(cloud).map(\.path) == [cloud] && FolderNames.steps("\(cloud)/合同/2026").map(\.path) == [cloud, "\(cloud)/合同", "\(cloud)/合同/2026"])
        // 逐字打出完整路径，进去以后也这样写。
        let token = try #require(FileQuery.lift("~/Library/Mobile Documents/com~apple~CloudDocs/合同/")?.tokens.first)
        #expect(token.title == "合同" && token.value == "at:\(cloud)/合同" && token.trail?.map(\.title) == ["iCloud 云盘"] && token.trail?.map(\.value) == ["at:\(cloud)"])
    }
    /// 名称里碰巧有减号、引号、筛选的写法，照样是第一条。
    @Test(arguments: ["a -v2.txt", "\"旧\" 报价.txt", "大小:>1mb 说明.txt", "报告 种类:图片 kind:audio 定稿.txt", "ext:pdf,md 改于:今天 甲.txt", "-草稿.txt"]) func 与名称完全相同的排第一_逐字打也一样(_ name: String) {
        for typed in [type(["~/Desktop/" + name]), type(("~/Desktop/" + name).map(String.init)), type(name.map(String.init), from: Self.home + "/Desktop")] {
            let matcher = FileMatcher(query(typed))
            func level(_ name: String, isHere: Bool = true) -> Int? { matcher.level(name, Names.key(name), .file, modified: nil, size: nil, isHere: isHere) }
            #expect(typed.place?.value == place(Self.home + "/Desktop") && level(name) == 0)
            for other in ["x" + name, "a.swift", "报价.md", "草稿.md"] { #expect(level(other) != 0, "\(other)") }
            #expect(level(name, isHere: false) != 0)
        }
        #expect(FileQuery.parse(name).literals.isEmpty)   // 没有确切位置就没有这回事
    }
    @Test func 带着别处来的筛选_只拿剩下的文字当一整串() {
        // 一个是进文件夹之前写的，一个是在上一级里写的。
        for filters in [FileQuery.lift("ext:pdf ")!.tokens, FileQuery.lift("ext:pdf ", at: FileToken.place(.init(root: nil, path: Self.home)).token)!.tokens] {
            var typed = type(["~/Desktop/a -v2.txt"]); typed.filters = filters
            #expect(query(typed).literals == ["a -v2.txt"] && FileMatcher(query(typed)).level("a -v2.txt", Names.key("a -v2.txt"), .file, modified: nil, size: nil, isHere: true) == 0)
        }
        // 剩下的那一段也完全相同：排在更短的不相干的前面，只让着整串都相同的。
        let named = FileMatcher(query(type("ext:txt a -v2.txt".map(String.init), from: Self.home)))
        #expect(["ext:txt a -v2.txt", "a -v2.txt", "a.txt", "ab.txt"].map { named.level($0, Names.key($0), .file, modified: nil, size: nil, isHere: true) } == [0, 1, 2, 2])
        let here = query(type("ext:pdf a.txt".map(String.init), from: Self.home))
        #expect(here.literals == ["ext:pdf a.txt", "a.txt"] && FileMatcher(here).level("a.txt", Names.key("a.txt"), .file, modified: nil, size: nil, isHere: true) == 1)
    }

    @Test func 标签写出去读得回来_别的来源的不认() {
        let id = UUID()
        for token: FileToken in [.folder("合同:旧"), .suffix("pdf"), .place(.init(root: id, path: "甲/乙")), .place(.init(root: id, path: "")), .place(.init(root: nil, path: "/a/b")), .choosing(text: "报价 -草稿"),
                                 .only(path: "/甲/合同: 旧 ext:pdf.png"), .only(path: "/甲/没有后缀")]
            + FileType.allCases.map(FileToken.type) + FilePeriod.allCases.map(FileToken.modified) + FileSize.Relation.allCases.map { .size(FileSize($0, 1_234_567)) } {
            #expect(FileToken(token.token) == token)
        }
        #expect(FileToken(SearchToken(id: "a", source: "apps", title: "", symbol: "", value: "ext:pdf")) == nil)
        for value in ["pdf", "at:不是编号/甲", "x:甲", "kind:很好", "size:>1", "only:", "only:报价.png"] { #expect(FileToken(SearchToken(id: "a", source: "files", title: "", symbol: "", value: value)) == nil) }
        #expect(FileToken.place(.init(root: id, path: "")).token(title: "工作目录").title == "工作目录")
    }
    @Test func 只看一个文件的标签_不是位置也不是筛选_逐字打不出来() throws {
        let path = Self.home + "/Desktop/登录报错.png", token = FileToken.only(path: path).token
        #expect(token.title == "登录报错.png" && token.trail == nil && !token.isFilter && token.value == "only:" + path)
        func isOnly(_ token: SearchToken) -> Bool { if case .only? = FileToken(token) { true } else { false } }
        // 照着路径打、照着标签里存的写法打，整段粘贴也一样。
        let here = FileToken.place(.init(root: nil, path: Self.home + "/Desktop")).token
        for text in [path, path + " ", path + "/", "\"\(path)\" ", "~/Desktop/登录报错.png", "only:" + path, "only:\(path) ", "only:/报价.png ", "ONLY:报价.png "] {
            for place in [nil, here] {
                for pieces in [[text], text.map(String.init)] {
                    var place = place, rest = ""
                    for piece in pieces {
                        guard let lifted = FileQuery.lift(rest + piece, at: place) else { rest += piece; continue }
                        #expect(!lifted.tokens.contains(where: isOnly), "\(text)")
                        place = lifted.tokens.last { $0.trail != nil } ?? place; rest = lifted.rest
                    }
                }
            }
        }
        // 当条件看时等于没有它。
        #expect(FileQuery(SearchRequest(session: UUID(), text: "报价", tokens: [token])) == .parse("报价"))
    }
    @Test func 名称的级别取最差的一个词_后缀任一_排除不看拼音() {
        func level(_ text: String, _ name: String) -> Int? { FileMatcher(.parse(text)).level(Names.key(name)) }
        #expect(level("报价单", "报价单.pdf") == 0 && level("报价 定稿", "报价单-定稿.pdf") == 3 && level("报价 二期", "报价单-定稿.pdf") == nil)
        #expect(level("bjd ext:pdf", "报价单.PDF") == 2 && level("报价 ext:md", "报价单.pdf") == nil && level("报价 ext:md ext:pdf", "报价单.pdf") == 1)
        #expect(level("ext:pdf", "报价单.pdf") == 3 && level("ext:pdf", "pdf") == nil)
        #expect(level("报价 -草稿", "报价单-草稿.pdf") == nil && level("报价 -caogao", "报价单-草稿.pdf") == 1)
        #expect(level("（终稿", "报价(终稿).pdf") == 3)
    }
    @Test func 目录线索依次命中上级_不必相邻() {
        func accepts(_ text: String, _ path: String) -> Bool { FileMatcher(.parse(text)).accepts(ancestors: path.split(separator: "/").map { [Names.key(String($0))] }) }
        #expect(accepts("工作/合同/", "工作/客户/合同") && accepts("ht/", "工作/合同") && accepts("合/", "工作/合同"))
        #expect(!accepts("合同/工作/", "工作/合同") && !accepts("合同/合同/", "工作/合同") && !accepts("合同/", ""))
    }
}

@Suite struct 不查找 {
    private func allows(_ path: String, _ rules: [ExcludeRule] = ExcludeRule.defaults, under base: String = "/w", isFolder: Bool = false, hidden: Set<String> = []) -> Bool {
        ExcludeFilter(rules).allows(path, under: base, isFolder: isFolder, isHidden: hidden.contains)
    }
    @Test func 默认跳过隐藏目录_几个目录名和包的内部() {
        #expect(allows("/w/a/报价.pdf") && allows("/w/.zshrc") && allows("/w/资料", isFolder: true))
        for path in ["/w/.cache/a", "/w/x/.git/config", "/w/Node_Modules/a.js", "/w/.build/a", "/w/图库.photoslibrary/a.jpg", "/w/Library/a"] { #expect(!allows(path, hidden: ["/w/Library"]), "\(path)") }
        #expect(!allows("/w/.git", isFolder: true) && allows("/w/x/.git") && allows("/w/build/a"))
        #expect(allows("/w/图库.photoslibrary", isFolder: true) && allows("/w/v2.1/a"))
        #expect(allows("/w/.cache/a", [], hidden: ["/w/.cache"]) && allows("/w/图库.photoslibrary/a.jpg", []))
    }
    @Test func 应用从不列出_关掉包的规则也一样() {
        #expect(!allows("/w/流水账.app", isFolder: true) && !allows("/w/流水账.APP", [], isFolder: true) && allows("/w/流水账.app/Contents/a", []))
    }
    @Test func 后缀与目录路径() {
        let rules: [ExcludeRule] = [.suffix("tmp"), .path("/w/旧的")]
        #expect(!allows("/w/a.TMP", rules) && allows("/w/a.tmp/b", rules) && allows("/w/tmp", rules))
        #expect(!allows("/w/旧的", rules, isFolder: true) && !allows("/w/旧的/a/b", rules) && allows("/w/旧的2/a", rules) && allows("/w/x/旧的/a", rules))
    }
    @Test func 用户自己选的目录和它的上级不受规则约束() {
        #expect(allows("/x/.config/a", under: "/x/.config") && allows("/x/.config", under: "/x/.config", isFolder: true) && allows("/a/.b/a", under: "/", hidden: ["/a"]) == false)
        #expect(!allows("/其他/a", under: "/w") && !allows("/w2/a", under: "/w") && allows("/a/b", under: "/"))
    }
    @Test func 输入框里的字认成哪种规则() {
        let home = URL.homeDirectory.path
        let table: [(String, ExcludeRule?)] = [
            (" *.TMP ", .suffix("tmp")), ("*.tar.gz", .suffix("tar.gz")), ("dist", .name("dist")), ("dist/", .name("dist")), ("/a//b/", .path("/a/b")), ("~/下载/旧", .path("\(home)/下载/旧")), ("/a", .path("/a")),
            ("", nil), ("  ", nil), ("*.", nil), ("*", nil), ("a*", nil), ("*.a*", nil), ("a/b", nil), ("/", nil), ("~/", nil),
        ]
        for (text, rule) in table { #expect(ExcludeRule(text) == rule, "\(text)") }
        #expect((ExcludeRule.defaults + [.suffix("tmp"), .path("\(home)/甲"), .path("/乙")]).map(\.title) == ["隐藏文件夹", ".git", "node_modules", ".build", "应用包内部", "*.tmp", "~/甲", "/乙"])
    }
}
