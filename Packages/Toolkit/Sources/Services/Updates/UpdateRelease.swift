import Foundation

/// 发布列表里的一个版本。
public struct UpdateRelease: Equatable, Sendable {
    /// 三个附件的下载地址。`size` 是列表里写的压缩包大小，只拿来显示，核对以清单为准。
    public struct Files: Equatable, Sendable {
        public let archive: URL, manifest: URL, signature: URL, size: Int
        public init(archive: URL, manifest: URL, signature: URL, size: Int) { self.archive = archive; self.manifest = manifest; self.signature = signature; self.size = size }
    }
    public let version: AppVersion
    /// 写着更新内容的网页。
    public let page: URL
    /// 三个没齐就是 `nil`：发布的人可能还在传。
    public let files: Files?
    /// 把记下的拼回来。查到的都由 `newest` 给。
    public init(version: AppVersion, page: URL, files: Files?) { self.version = version; self.page = page; self.files = files }

    /// 比当前高的里面取最高的，没有就是 `nil`。预发布也算：0.4.0 及更早的都标着预发布。
    /// - Parameters:
    ///   - list: GitHub `releases` 接口的正文。
    ///   - needsFiles: 有公钥时传 `true`，跳过附件没齐的。没有公钥的只比版本号，不下载。
    public static func newest(in list: Data, after current: AppVersion, needsFiles: Bool) throws(UpdateError) -> UpdateRelease? {
        guard let entries = try? JSONDecoder().decode([Entry].self, from: list) else { throw .unreadableList }
        return entries.filter { !$0.draft }.compactMap(UpdateRelease.init)
            .filter { $0.isOffered(after: current, needsFiles: needsFiles) }.max { $0.version < $1.version }
    }
    func isOffered(after current: AppVersion, needsFiles: Bool) -> Bool { version > current && (!needsFiles || files != nil) }

    private init?(_ entry: Entry) {
        // 不是版本号的标签跳过，不算格式不对。
        guard let version = AppVersion(tag: entry.tag_name) else { return nil }
        // 传到一半的附件也在列表里，只是状态不同。
        func asset(_ name: String) -> Entry.Asset? { entry.assets.first { $0.name == name && $0.state == "uploaded" } }
        self.version = version; page = entry.html_url
        files = if let archive = asset(UpdateManifest.archiveName(for: version)), let manifest = asset(UpdateManifest.fileName), let signature = asset(UpdateManifest.signatureName) {
            Files(archive: archive.browser_download_url, manifest: manifest.browser_download_url, signature: signature.browser_download_url, size: archive.size)
        } else { nil }
    }
    private struct Entry: Decodable {
        struct Asset: Decodable { var name: String, state: String, size: Int, browser_download_url: URL }
        var tag_name: String, html_url: URL, draft: Bool, assets: [Asset]
    }
}
