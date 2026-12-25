import Contracts
import Foundation
import SearchCommon
import UniformTypeIdentifiers

/// 把一项命中写成面板里的一行：名称、在哪里、日期（画板 SearchFile、BaseSearchBody）。
enum FileRows {
    static let gone = "文件不在原处了"

    /// - Parameter isGone: 执行时发现不在了。行留在原处但不能再执行，免得回车落到补上来的另一个文件（HST-04）。
    static func row(_ hit: FileHit, in places: FilePlaces, isGone: Bool, now: Date = .now, actions: [SearchResult.Action]) -> SearchResult {
        let url = URL(filePath: hit.path, directoryHint: hit.kind == .folder ? .isDirectory : .notDirectory)
        let day = hit.modified.map { date($0, now: now) }
        let details = [day.map { SearchResult.Detail(label: "修改", value: $0) }, hit.size.map { SearchResult.Detail(label: "大小", value: size($0)) }].compactMap(\.self)
        return SearchResult(id: hit.path, title: hit.name, icon: .file(url), subtitle: places.subtitle(of: hit.path), origin: "文件", level: hit.level,
                            accessories: [day.map { .text($0) }, hit.level == 4 ? .tag("正文") : nil].compactMap(\.self),
                            isDimmed: isGone, unavailable: isGone ? gone : nil,
                            preview: !isGone && hasPreview(hit) ? SearchResult.Preview(file: url, details: details) : nil,
                            quickLook: isGone ? nil : url, details: details, actions: isGone ? [] : actions,
                            category: hit.kind == .folder && !Packages.contains(hit.name) ? .folders : .files)
    }

    /// 「12月20日」，不是今年的带年份。
    static func date(_ date: Date, now: Date = .now) -> String {
        let calendar = Calendar(identifier: .gregorian), day = calendar.dateComponents([.year, .month, .day], from: date)
        let year = day.year == calendar.component(.year, from: now) ? "" : "\(day.year!)年"
        return "\(year)\(day.month!)月\(day.day!)日"
    }
    static func size(_ bytes: Int64) -> String { bytes.formatted(.byteCount(style: .file).locale(Locale(identifier: "zh-Hans"))) }

    /// 有得看的才占预览栏：图片、PDF、影音、演示、表格、文字处理。只看后缀，不为此读文件；文本、代码、目录没有。
    static func hasPreview(_ hit: FileHit) -> Bool {
        if hit.kind == .link || hit.kind == .folder && !Packages.contains(hit.name) { return false }
        let suffix = (hit.name as NSString).pathExtension.lowercased()
        if ["doc", "docx", "pages", "odt"].contains(suffix) { return true }
        guard !suffix.isEmpty, let type = UTType(filenameExtension: suffix) else { return false }
        return [.image, .pdf, .audiovisualContent, .presentation, .spreadsheet].contains(where: type.conforms) && !type.conforms(to: .text)
    }
}
