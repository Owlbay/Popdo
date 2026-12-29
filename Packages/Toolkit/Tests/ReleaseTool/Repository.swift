import CryptoKit
import Foundation
import Updates

/// 要发版的仓库：版本号、构建号与公钥都从它的 `Config` 读。
struct Repository {
    static let base = "Config/Base.xcconfig", app = "Config/App.xcconfig", publicKey = "UPDATE_PUBLIC_KEY"
    let root: URL

    /// 从配置文件的文字里取一项。`//` 之后是注释，写了几遍的以最后一遍为准，与 Xcode 一致。
    static func value(of name: String, in text: String) -> String? {
        text.split(separator: "\n").compactMap { line -> String? in
            let code = line.firstRange(of: "//").map { line[..<$0.lowerBound] } ?? line
            let sides = code.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
            return sides.count == 2 && sides[0] == name ? sides[1] : nil
        }.last
    }
    private func text(of file: String) throws -> String { try String(contentsOf: root.appending(path: file), encoding: .utf8) }
    private func git(_ arguments: String...) throws -> String { try run("/usr/bin/git", ["-C", root.path] + arguments) }

    /// 配置里没写或空着都是空串。
    func configuredKey() throws -> String { Self.value(of: Self.publicKey, in: try text(of: Self.app)) ?? "" }
    func configuredVersion() throws -> (version: AppVersion, build: Int) { try Self.version(in: text(of: Self.base)) }
    private static func version(in text: String) throws -> (version: AppVersion, build: Int) {
        guard let version = value(of: "MARKETING_VERSION", in: text).flatMap({ AppVersion($0) }), let build = value(of: "CURRENT_PROJECT_VERSION", in: text).flatMap({ Int($0) }) else {
            throw Stop("\(base) 里的 MARKETING_VERSION 要是三段数字，CURRENT_PROJECT_VERSION 要是整数")
        }
        return (version, build)
    }

    // MARK: 建钥匙

    /// - Returns: 公钥。私钥只进钥匙串。
    func createKey(in keys: some KeyStore) throws -> String {
        if let key = try keys.read() {
            say("钥匙串里已经有一把，没有改动。它的公钥是：")
            return UpdateKey.text(for: key.publicKey)
        }
        // 配置里已经有公钥，说明发过版。这时新建一把，已经装出去的版本就都收不到更新了。
        guard try configuredKey().isEmpty else {
            throw Stop("\(Self.app) 里已经有公钥，钥匙串里却没有对应的私钥。按 scripts/release/README.md 从备份放回去，不要另建一把。私钥确实丢了，先把 \(Self.publicKey) 清空再运行")
        }
        var key = Curve25519.Signing.PrivateKey()
        // 配置文件把 // 当成注释，公钥里带着它就写不进去。
        while UpdateKey.text(for: key.publicKey).contains("//") { key = Curve25519.Signing.PrivateKey() }
        try keys.add(key)
        guard try keys.read()?.rawRepresentation == key.rawRepresentation else { throw Stop("私钥存进钥匙串后读回来不一样，不要用这一把") }
        say("私钥已存进钥匙串，现在就按 scripts/release/README.md 备份。把下面的公钥填到 \(Self.app) 的 \(Self.publicKey)：")
        return UpdateKey.text(for: key.publicKey)
    }

    // MARK: 构建之前

    /// 不用构建就能查的都在这里。
    /// - Parameter overrides: 交给 `xcodebuild` 的 `名字=值`，试打包时用它传临时公钥。
    func ready(overrides: [String] = [], keys: some KeyStore) throws -> AppVersion {
        guard try git("status", "--porcelain").isEmpty else { throw Stop("工作区有没提交的改动。先提交或挪走再打包，发出去的包才对得上一个提交") }
        let (version, build) = try configuredVersion()
        // 标签是公开 Release 时在 GitHub 上建的，本机不一定有。
        do { _ = try git("fetch", "--quiet", "origin", "refs/tags/*:refs/tags/*") } catch { throw Stop("没能从 origin 取到标签，不知道上一版是多少。原因见上，解决后再打包") }
        let tags = try git("tag", "--list", "v*").split(separator: "\n").compactMap { tag in AppVersion(String(tag.dropFirst())) }
        if let last = tags.max() {
            let advice = "改 \(Self.base) 的 MARKETING_VERSION 与 CURRENT_PROJECT_VERSION，两个都要变大，提交后再打包"
            guard version > last else { throw Stop("版本号 \(version) 没有比上一个标签 v\(last) 高。\(advice)") }
            let lastBuild = try Self.version(in: git("show", "v\(last):\(Self.base)")).build
            guard build > lastBuild else { throw Stop("构建号 \(build) 没有比 v\(last) 的 \(lastBuild) 高，已装的版本不会认它是新版本。\(advice)") }
        }
        let given = overrides.last { $0.hasPrefix(Self.publicKey + "=") }.map { String($0.dropFirst(Self.publicKey.count + 1)) }
        _ = try pair(keys, with: given ?? configuredKey(), from: Self.app)
        return version
    }
    /// 取出私钥，并确认公钥是同一对。
    private func pair(_ keys: some KeyStore, with text: String, from place: String) throws -> Curve25519.Signing.PrivateKey {
        guard let secret = try keys.read() else {
            throw Stop("钥匙串里没有更新签名的私钥。从没建过：运行 scripts/release/make-key。以前建过、换了电脑：按 scripts/release/README.md 从备份放回去，不要另建一把")
        }
        let own = UpdateKey.text(for: secret.publicKey), advice = "钥匙串里那把的公钥是 \(own)，应当写在 \(Self.app) 的 \(Self.publicKey)"
        guard !text.isEmpty else { throw Stop("\(place) 里没有公钥，这样的版本收不到以后的更新。\(advice)") }
        guard UpdateKey(text) != nil else { throw Stop("\(place) 里的公钥写坏了：\(text)。\(advice)") }
        guard text == own else { throw Stop("\(place) 里的公钥与钥匙串里的私钥不是一对。\(advice)。已经发过版的不要改公钥，去找回原来的私钥") }
        return secret
    }

    // MARK: 构建之后

    /// 把打好的应用做成三个附件。先查完再写文件，查不过不会留下没签名的包。
    func sign(_ app: AppBundle, into folder: URL, keys: some KeyStore) throws {
        let (version, build) = try configuredVersion()
        guard app.version == version, app.build == build else {
            throw Stop("应用包里是 \(app.version)（\(app.build)），\(Self.base) 里是 \(version)（\(build)），两处不一致")
        }
        let secret = try pair(keys, with: app.updateKey, from: "应用包")
        let archive = folder.appending(path: UpdateManifest.archiveName(for: version))
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // 不带扩展属性，否则压缩包里会多出一批 ._ 开头的文件。
        try run("/usr/bin/ditto", ["-c", "-k", "--norsrc", "--noextattr", "--keepParent", app.url.path, archive.path])
        let packed = try Data(contentsOf: archive)
        let manifest = try UpdateManifest(version: version, build: build, minimumSystem: app.minimumSystem, size: packed.count, sha256: SHA256.hash(data: packed)).encoded()
        try manifest.write(to: folder.appending(path: UpdateManifest.fileName))
        try UpdateManifest.signature(for: manifest, with: secret).write(to: folder.appending(path: UpdateManifest.signatureName))
    }
}
