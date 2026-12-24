import Contracts
import Foundation
import SearchCommon
import Testing

@Suite struct 查询语法 {
    /// 例子写成「词|目录|后缀|排除」。
    private func shape(_ query: FileQuery) -> String {
        [query.words, query.folders, query.extensions, query.excluded].map { $0.joined(separator: ",") }.joined(separator: "|")
    }
    @Test func 语法表逐行() {
        let table = [
            ("合同/报价 ext:pdf -草稿", "报价|合同|pdf|草稿"),
            ("报价 二期", "报价,二期|||"), ("甲/乙/词", "词|甲,乙||"), ("甲/乙/", "|甲,乙||"), ("/甲//乙", "乙|甲||"), ("~/文稿/报价", "报价|文稿||"),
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
            ("ext: ", nil), ("-草稿 ", nil), ("- ", nil), ("-甲/乙", nil), ("报价 单", nil), ("/报价", nil), ("https://a.com/b ", nil), ("", nil),
        ]
        for (text, expected) in table { #expect(lift(text) == expected, "\(text)") }
        let tokens = try #require(FileQuery.lift("合同/合同/ext:pdf ")).tokens
        #expect(tokens.map(\.title) == ["合同", "合同", "PDF"] && tokens.map(\.symbol) == ["folder", "folder", ""] && Set(tokens.map(\.id)).count == 3 && tokens.allSatisfy { $0.source == "files" })
    }
    /// 提不提成标签，要找的东西必须一样。
    @Test func 提成标签前后是同一个查询() {
        for text in ["合同/报价 ext:pdf -草稿", "甲/乙/ ext:pdf 词", "合同/-草稿 ", "合同/ext:pdf 报价"] {
            let lifted = FileQuery.lift(text)!
            #expect(FileQuery(SearchRequest(session: UUID(), text: lifted.rest, tokens: lifted.tokens)) == .parse(text), "\(text)")
        }
    }
    @Test func 标签写出去读得回来_别的来源的不认() {
        let id = UUID()
        for token: FileToken in [.folder("合同:旧"), .suffix("pdf"), .place(.init(root: id, path: "甲/乙")), .place(.init(root: id, path: "")), .place(.init(root: nil, path: "/a/b")), .choosing(text: "报价 -草稿")] {
            #expect(FileToken(token.token) == token)
        }
        #expect(FileToken(SearchToken(id: "a", source: "apps", title: "", symbol: "", value: "ext:pdf")) == nil)
        for value in ["pdf", "at:不是编号/甲", "x:甲"] { #expect(FileToken(SearchToken(id: "a", source: "files", title: "", symbol: "", value: value)) == nil) }
        #expect(FileToken.place(.init(root: id, path: "")).token(title: "工作目录").title == "工作目录")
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
