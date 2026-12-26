import Contracts
import Foundation
import SearchCommon
import Synchronization
import UniformTypeIdentifiers
import Words

/// 把一项命中写成面板里的一行：名称、在哪里、日期（画板 SearchFile、BaseSearchBody）。
enum FileRows {
    static let gone = tr("文件不在原处了")
    /// 「固定」一组里的：不在了，盘没插，不让看。
    static let lost = tr("不在了"), offline = tr("磁盘未连接"), denied = tr("没有权限")
    /// 固定的行查找时在行尾画图钉，与命令的一样。
    static let pin = SearchResult.Accessory.symbol("pin.fill", name: tr("已固定"))
    private static let origin = tr("文件"), modified = tr("修改"), bytes = tr("大小"), skipped = SearchResult.Accessory.tag(tr("不查找")), contents = SearchResult.Accessory.tag(tr("正文"))

    /// - Parameters:
    ///   - place: 正在浏览的文件夹。就在这一层的不写在哪里，更深的从它往下写。
    ///   - isSkipped: 平时找不到它，标「不查找」。
    ///   - enter: 进去后的位置标签，不给就照路径造。
    ///   - showsDate: 列「略过了的」时不写日期（画板「列出略过的」）。
    static func row(_ hit: FileHit, in places: FilePlaces, place: String? = nil, isSkipped: Bool = false, enter: SearchToken? = nil, showsDate: Bool = true, now: Date = .now, actions: [SearchResult.Action],
                    verify: (@MainActor @Sendable () async -> String?)? = nil, container: SearchToken? = nil) -> SearchResult {
        let name = hit.name, category = FileHit.category(of: name, hit.kind, leadsToFolder: hit.leadsToFolder), isFolder = category == .folders, url = URL(filePath: hit.path, directoryHint: hit.kind == .folder ? .isDirectory : .notDirectory)
        let day = hit.modified.map { date($0, now: now) }, steps = place.flatMap { FilePlaces.steps(to: hit.path, from: $0) }
        let details = [day.map { SearchResult.Detail(label: modified, value: $0) }, hit.leadsToFolder ? nil : hit.size.map { SearchResult.Detail(label: bytes, value: size($0)) }].compactMap(\.self)
        // 浏览个人目录时与访达、与上面那条路径写得一样。
        let title = place == FilePlaces.home && steps == nil && isFolder ? FolderNames.home[name] : nil
        return SearchResult(id: hit.path, title: title ?? name, icon: .file(url), subtitle: place == nil ? places.subtitle(of: hit.path) : steps, origin: origin, level: hit.level,
                            accessories: [showsDate ? day.map { .text($0) } : nil, isSkipped ? skipped : nil, hit.level == 4 ? contents : nil].compactMap(\.self),
                            preview: hasPreview(hit) ? SearchResult.Preview(file: url, details: details) : nil, quickLook: url, details: details, actions: actions,
                            category: category, dragFile: url, isRemote: hit.isRemote,
                            enter: isFolder ? enter ?? FileToken.place(.init(root: nil, path: hit.path)).token : nil, isDeeper: steps != nil, verify: verify, container: container)
    }
    /// 空着时「文件夹」一类里的一个去处：只写名字，不去看里面，连图标也不向磁盘要。
    static func spot(_ path: String, _ title: String, _ symbol: String, actions: [SearchResult.Action], container: SearchToken?, verify: @escaping @MainActor @Sendable () async -> String?) -> SearchResult {
        let url = URL(filePath: path, directoryHint: .isDirectory)
        return SearchResult(id: path, title: title, icon: .symbol(symbol), origin: origin, level: 3, quickLook: url, actions: actions, category: .folders, dragFile: url,
                            enter: FileToken.place(.init(root: nil, path: path)).token, verify: verify, container: container)
    }
    /// 刚打开时「固定」一组里的一行，全照存下的写，不去看盘（决策 11）。找到新路径以后还是这一行。
    /// - Parameters:
    ///   - id: 行号，列着的时候不变。
    ///   - isSure: 路径刚核对过。外接盘上的没核对过不给拖：同一处可能已经挂着另一块盘。
    static func pinned(_ pin: PinnedFile, id: String, isSure: Bool, in places: FilePlaces, actions: [SearchResult.Action], container: SearchToken?, verify: @escaping @MainActor @Sendable () async -> String?) -> SearchResult {
        let path = pin.place.path, url = URL(filePath: path, directoryHint: pin.isFolder ? .isDirectory : .notDirectory)
        return SearchResult(id: id, title: pin.place.title, icon: .symbol(pin.isFolder ? "folder" : "doc"), subtitle: places.subtitle(of: path), origin: origin, level: 0, quickLook: url, actions: actions,
                            category: pin.isFolder ? .folders : .files, dragFile: isSure || !path.hasPrefix("/Volumes/") ? url : nil,
                            enter: pin.isFolder ? FileToken.place(.init(root: nil, path: path)).token : nil, verify: verify, container: container, pinnedAt: pin.pinnedAt)
    }

    /// 「12月20日」，不是今年的带年份。
    static func date(_ date: Date, now: Date = .now) -> String {
        Words.date(date, Calendar.current.isDate(date, equalTo: now, toGranularity: .year) ? .dateTime.month().day() : .dateTime.year().month().day(), locale: locale)
    }
    private static let locale = Words.locale
    /// 写一次要几微秒，同一层接着打字时每行都要重写，所以记着。
    static func size(_ bytes: Int64) -> String {
        if let text = sizes.withLock({ $0[bytes] }) { return text }
        let text = Words.size(bytes, locale: locale)
        sizes.withLock { if $0.count > FolderLevel.limit * 4 { $0 = [:] }; $0[bytes] = text }
        return text
    }
    private static let sizes = Mutex<[Int64: String]>([:])

    /// 有得看的才占预览栏：图片、PDF、影音、演示、表格、文字处理。只看后缀，不为此读文件；文本、代码、目录没有。
    static func hasPreview(_ hit: FileHit) -> Bool {
        if hit.kind == .link || hit.kind == .folder && !Packages.contains(hit.name) { return false }
        let suffix = (hit.name as NSString).pathExtension.lowercased()
        if suffix.isEmpty { return false }
        if let answer = previews.withLock({ $0[suffix] }) { return answer }
        let answer = hasPreview(suffix)
        previews.withLock { $0[suffix] = answer }
        return answer
    }
    private static let previews = Mutex<[String: Bool]>([:])
    private static func hasPreview(_ suffix: String) -> Bool {
        if ["doc", "docx", "pages", "odt"].contains(suffix) { return true }
        guard let type = UTType(filenameExtension: suffix) else { return false }
        return [.image, .pdf, .audiovisualContent, .presentation, .spreadsheet].contains(where: type.conforms) && !type.conforms(to: .text)
    }
}

/// 每一行的动作都要写的字。一层里可能有上千行，只取一次。
enum RowWords {
    static let open = tr("打开"), notOpened = tr("没有打开"), enter = tr("进入"), preview = tr("预览"), openWith = tr("打开方式"), reveal = tr("在访达中显示"), here = tr("只在这里搜索")
    static let container = tr("看所在的文件夹"), terminal = tr("在终端打开"), info = tr("显示简介"), share = tr("分享…")
    static let addFolder = tr("添加到搜索目录"), addingFolder = tr("正在添加到搜索目录"), notAdded = tr("没有添加")
    static let copyFile = tr("复制文件"), copyPath = tr("复制路径"), copyName = tr("复制名称"), notCopied = tr("没有复制")
    static let rename = tr("改名…"), renaming = tr("正在改名"), notRenamed = tr("没有改名")
    static let move = tr("移动到…"), moving = tr("正在移动"), notMoved = tr("没有移动"), copy = tr("复制到…"), copying = tr("正在复制")
    static let trash = tr("移到废纸篓"), trashing = tr("正在移到废纸篓"), notTrashed = tr("没有移到废纸篓")
    static let pin = tr(key: .init("pin.add", defaultValue: "固定", comment: "动作：把这个文件、文件夹或应用固定在搜索面板里"))
    static let unpin = tr("取消固定"), pinning = tr("正在固定"), notPinned = tr("没有固定")
    static let setAlias = tr("设置别名…"), settingAlias = tr("正在设置别名"), noAlias = tr("没有设置别名"), done = tr("完成")
}
