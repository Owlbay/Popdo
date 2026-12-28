import Foundation
import Testing
@testable import Updates

@Suite struct 从发布列表挑版本 {
    private static let names = ["update.json", "update.json.sig"]
    private func asset(_ name: String, state: String = "uploaded", size: Int = 7) -> [String: Any] {
        ["name": name, "state": state, "size": size, "browser_download_url": "https://github.com/a/b/releases/download/\(name)", "content_type": "application/zip"]
    }
    private func release(_ version: String, tag: String? = nil, draft: Bool = false, prerelease: Bool = true, assets: [[String: Any]]? = nil) -> [String: Any] {
        ["tag_name": tag ?? "v\(version)", "html_url": "https://github.com/a/b/releases/tag/v\(version)", "draft": draft, "prerelease": prerelease, "body": NSNull(),
         "assets": assets ?? [asset("Popdo-\(version)-arm64.zip", size: 9_574_976)] + Self.names.map { asset($0) }]
    }
    private func newest(_ list: [[String: Any]], after current: String = "0.2.0", needsFiles: Bool = true) throws -> UpdateRelease? {
        try UpdateRelease.newest(in: JSONSerialization.data(withJSONObject: list), after: #require(AppVersion(current)), needsFiles: needsFiles)
    }

    @Test func 取最高的_不看次序也不按字符串比() throws {
        let found = try #require(try newest([release("0.9.0"), release("0.10.0"), release("0.3.0")]))
        #expect(found.version == AppVersion("0.10.0") && found.page.absoluteString == "https://github.com/a/b/releases/tag/v0.10.0")
        let files = try #require(found.files)
        #expect(files.archive.lastPathComponent == "Popdo-0.10.0-arm64.zip" && files.manifest.lastPathComponent == "update.json" && files.signature.lastPathComponent == "update.json.sig" && files.size == 9_574_976)
        #expect(try newest([release("0.9.0")], after: "0.10.0") == nil)
    }
    @Test func 相同与更低的不算新() throws {
        #expect(try newest([release("0.2.0"), release("0.1.0")]) == nil)
        #expect(try newest([]) == nil)
    }
    @Test func 预发布与正式版都算() throws {
        #expect(try newest([release("0.3.0", prerelease: false), release("0.4.0", prerelease: true)])?.version == AppVersion("0.4.0"))
        #expect(try newest([release("0.4.0", prerelease: false), release("0.3.0", prerelease: true)])?.version == AppVersion("0.4.0"))
    }
    @Test func 撤下的与标签不是版本号的跳过() throws {
        #expect(try newest([release("0.5.0", draft: true), release("0.4.0", tag: "nightly"), release("0.3.0")])?.version == AppVersion("0.3.0"))
    }
    @Test func 三个附件没齐的跳过() throws {
        let zip = "Popdo-0.4.0-arm64.zip", all = [zip] + Self.names
        for missing in all {
            #expect(try newest([release("0.4.0", assets: all.filter { $0 != missing }.map { asset($0) }), release("0.3.0")])?.version == AppVersion("0.3.0"), "缺 \(missing)")
            // 还在传的那一个也算没有。
            #expect(try newest([release("0.4.0", assets: all.map { asset($0, state: $0 == missing ? "starter" : "uploaded") })]) == nil, "\(missing) 没传完")
        }
        // 别的版本的压缩包不顶用。
        #expect(try newest([release("0.4.0", assets: (["Popdo-0.3.0-arm64.zip"] + Self.names).map { asset($0) })]) == nil)
    }
    @Test func 没有公钥时只比版本号() throws {
        let found = try #require(try newest([release("0.4.0", assets: []), release("0.3.0")], needsFiles: false))
        #expect(found.version == AppVersion("0.4.0") && found.files == nil)
        #expect(try newest([release("0.5.0", draft: true), release("0.2.0", assets: [])], needsFiles: false) == nil)
    }
    @Test func 列表读不懂时不当成没有新版本() throws {
        let current = try #require(AppVersion("0.2.0"))
        for text in ["", "<html></html>", #"{"message": "Not Found"}"#, #"[{"tag": "v0.3.0"}]"#] {
            #expect(throws: UpdateError.unreadableList, "\(text)") { try UpdateRelease.newest(in: Data(text.utf8), after: current, needsFiles: true) }
        }
    }
}
