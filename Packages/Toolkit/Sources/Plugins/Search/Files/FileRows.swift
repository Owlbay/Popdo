import Contracts
import Foundation
import SearchCommon
import Synchronization
import UniformTypeIdentifiers

/// 把一项命中写成面板里的一行：名称、在哪里、日期（画板 SearchFile、BaseSearchBody）。
enum FileRows {
    static let gone = "文件不在原处了"
    /// 「固定」一组里的：不在了，盘没插，不让看。
    static let lost = "不在了", offline = "磁盘未连接", denied = "没有权限"
    /// 固定的行查找时在行尾画图钉，与命令的一样。
    static let pin = SearchResult.Accessory.symbol("pin.fill", name: "已固定")

    /// - Parameters:
    ///   - place: 正在浏览的文件夹。就在这一层的不写在哪里，更深的从它往下写。
    ///   - isSkipped: 平时找不到它，标「不查找」。
    ///   - enter: 进去后的位置标签，不给就照路径造。
    ///   - showsDate: 列「略过了的」时不写日期（画板「列出略过的」）。
    static func row(_ hit: FileHit, in places: FilePlaces, place: String? = nil, isSkipped: Bool = false, enter: SearchToken? = nil, showsDate: Bool = true, now: Date = .now, actions: [SearchResult.Action],
                    verify: (@MainActor @Sendable () async -> String?)? = nil, container: SearchToken? = nil) -> SearchResult {
        let name = hit.name, category = FileHit.category(of: name, hit.kind, leadsToFolder: hit.leadsToFolder), isFolder = category == .folders, url = URL(filePath: hit.path, directoryHint: hit.kind == .folder ? .isDirectory : .notDirectory)
        let day = hit.modified.map { date($0, now: now) }, steps = place.flatMap { FilePlaces.steps(to: hit.path, from: $0) }
        let details = [day.map { SearchResult.Detail(label: "修改", value: $0) }, hit.leadsToFolder ? nil : hit.size.map { SearchResult.Detail(label: "大小", value: size($0)) }].compactMap(\.self)
        // 浏览个人目录时与访达、与上面那条路径写得一样。
        let title = place == FilePlaces.home && steps == nil && isFolder ? FolderNames.home[name] : nil
        return SearchResult(id: hit.path, title: title ?? name, icon: .file(url), subtitle: place == nil ? places.subtitle(of: hit.path) : steps, origin: "文件", level: hit.level,
                            accessories: [showsDate ? day.map { .text($0) } : nil, isSkipped ? .tag("不查找") : nil, hit.level == 4 ? .tag("正文") : nil].compactMap(\.self),
                            preview: hasPreview(hit) ? SearchResult.Preview(file: url, details: details) : nil, quickLook: url, details: details, actions: actions,
                            category: category, dragFile: url, isRemote: hit.isRemote,
                            enter: isFolder ? enter ?? FileToken.place(.init(root: nil, path: hit.path)).token : nil, isDeeper: steps != nil, verify: verify, container: container)
    }
    /// 空着时「文件夹」一类里的一个去处：只写名字，不去看里面，连图标也不向磁盘要。
    static func spot(_ path: String, _ title: String, _ symbol: String, actions: [SearchResult.Action], container: SearchToken?, verify: @escaping @MainActor @Sendable () async -> String?) -> SearchResult {
        let url = URL(filePath: path, directoryHint: .isDirectory)
        return SearchResult(id: path, title: title, icon: .symbol(symbol), origin: "文件", level: 3, quickLook: url, actions: actions, category: .folders, dragFile: url,
                            enter: FileToken.place(.init(root: nil, path: path)).token, verify: verify, container: container)
    }
    /// 刚打开时「固定」一组里的一行，全照存下的写，不去看盘（决策 11）。找到新路径以后还是这一行。
    /// - Parameters:
    ///   - id: 行号，列着的时候不变。
    ///   - isSure: 路径刚核对过。外接盘上的没核对过不给拖：同一处可能已经挂着另一块盘。
    static func pinned(_ pin: PinnedFile, id: String, isSure: Bool, in places: FilePlaces, actions: [SearchResult.Action], container: SearchToken?, verify: @escaping @MainActor @Sendable () async -> String?) -> SearchResult {
        let path = pin.place.path, url = URL(filePath: path, directoryHint: pin.isFolder ? .isDirectory : .notDirectory)
        return SearchResult(id: id, title: pin.place.name, icon: .symbol(pin.isFolder ? "folder" : "doc"), subtitle: places.subtitle(of: path), origin: "文件", level: 0, quickLook: url, actions: actions,
                            category: pin.isFolder ? .folders : .files, dragFile: isSure || !path.hasPrefix("/Volumes/") ? url : nil,
                            enter: pin.isFolder ? FileToken.place(.init(root: nil, path: path)).token : nil, verify: verify, container: container, pinnedAt: pin.pinnedAt)
    }

    /// 「12月20日」，不是今年的带年份。
    static func date(_ date: Date, now: Date = .now) -> String {
        let calendar = Calendar(identifier: .gregorian), day = calendar.dateComponents([.year, .month, .day], from: date)
        let year = day.year == calendar.component(.year, from: now) ? "" : "\(day.year!)年"
        return "\(year)\(day.month!)月\(day.day!)日"
    }
    /// 写一次要几微秒，同一层接着打字时每行都要重写，所以记着。
    static func size(_ bytes: Int64) -> String {
        if let text = sizes.withLock({ $0[bytes] }) { return text }
        let text = byteCount.format(bytes)
        sizes.withLock { if $0.count > FolderLevel.limit * 4 { $0 = [:] }; $0[bytes] = text }
        return text
    }
    private static let sizes = Mutex<[Int64: String]>([:]), byteCount = ByteCountFormatStyle(style: .file, locale: Locale(identifier: "zh-Hans"))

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
