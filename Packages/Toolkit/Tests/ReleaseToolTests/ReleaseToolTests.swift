import CryptoKit
import Foundation
import Testing
@testable import ReleaseTool
@testable import Updates

/// 内存里的钥匙串。读写真钥匙串的那一小层不在这里测。
private final class MemoryKeys: KeyStore {
    var key: Curve25519.Signing.PrivateKey?, added = 0
    init(_ key: Curve25519.Signing.PrivateKey? = nil) { self.key = key }
    func read() -> Curve25519.Signing.PrivateKey? { key }
    func add(_ key: Curve25519.Signing.PrivateKey) { self.key = key; added += 1 }
}

/// 一个临时的小仓库，带着自己的「远端」和一个假的应用包。应用包里的可执行文件是系统自带的 `true`，只看不运行。
private final class Sample {
    let folder = FileManager.default.temporaryDirectory.appending(path: "popdo-release-\(UUID().uuidString)")
    let secret: Curve25519.Signing.PrivateKey, keys: MemoryKeys
    var root: URL { folder.appending(path: "repo") }
    var out: URL { folder.appending(path: "out") }
    var repository: Repository { Repository(root: root) }
    var publicKey: String { UpdateKey.text(for: secret.publicKey) }

    init() throws {
        var secret = Curve25519.Signing.PrivateKey()
        while UpdateKey.text(for: secret.publicKey).contains("//") { secret = Curve25519.Signing.PrivateKey() }
        self.secret = secret; keys = MemoryKeys(secret)
        try FileManager.default.createDirectory(at: root.appending(path: "Config"), withIntermediateDirectories: true)
        try run("/usr/bin/git", ["init", "--quiet", "--bare", folder.appending(path: "origin").path])
        try git("init", "--quiet")
        try git("remote", "add", "origin", folder.appending(path: "origin").path)
        try configure(version: "0.2.0", build: 2)
        // 只推到远端：公开 Release 时标签就是在那边建的，本机没有。
        try git("tag", "v0.2.0"); try git("tag", "v0.10.0-试"); try git("push", "--quiet", "origin", "v0.2.0"); try git("tag", "-d", "v0.2.0")
    }
    deinit { try? FileManager.default.removeItem(at: folder) }

    @discardableResult func git(_ arguments: String...) throws -> String {
        try run("/usr/bin/git", ["-C", root.path, "-c", "user.name=测试", "-c", "user.email=test@example.invalid", "-c", "commit.gpgsign=false", "-c", "tag.gpgsign=false"] + arguments)
    }
    /// 改配置并提交。`key` 不写就是对的那把。
    func configure(version: String, build: Int, key: String? = nil) throws {
        try Data("CURRENT_PROJECT_VERSION = \(build)\nMARKETING_VERSION = \(version) // 说明\n".utf8).write(to: root.appending(path: Repository.base))
        try Data("// UPDATE_PUBLIC_KEY = 旧的\nUPDATE_PUBLIC_KEY = \(key ?? publicKey)\n".utf8).write(to: root.appending(path: Repository.app))
        try git("add", "Config"); try git("commit", "--quiet", "--allow-empty", "-m", "\(version)")
    }
    func app(version: String = "0.3.0", build: String = "3", key: String? = nil, identifier: String = "local.popdo.app", executable: String = "/usr/bin/true", filler: Int = 0) throws -> AppBundle {
        let app = folder.appending(path: "products/Popdo.app"), contents = app.appending(path: "Contents")
        try? FileManager.default.removeItem(at: app)
        try FileManager.default.createDirectory(at: contents.appending(path: "MacOS"), withIntermediateDirectories: true)
        try FileManager.default.copyItem(atPath: executable, toPath: contents.appending(path: "MacOS/Popdo").path)
        let info = ["CFBundleIdentifier": identifier, "CFBundleExecutable": "Popdo", "CFBundlePackageType": "APPL", "CFBundleShortVersionString": version,
                    "CFBundleVersion": build, "LSMinimumSystemVersion": "15.0", "PopdoUpdateKey": key ?? publicKey]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0).write(to: contents.appending(path: "Info.plist"))
        if filler > 0 {
            try FileManager.default.createDirectory(at: contents.appending(path: "Resources"), withIntermediateDirectories: true)
            try Data(count: filler).write(to: contents.appending(path: "Resources/filler.bin"))
        }
        try run("/usr/bin/codesign", ["--force", "--sign", "-", app.path])
        return try AppBundle(app)
    }
    /// 做好一份能通过核对的发布物。
    func pack() throws { try configure(version: "0.3.0", build: 3); try repository.sign(app(), into: out, keys: keys) }
    /// 不经过 `sign` 的检查，直接用对的私钥给任意应用包做清单和签名。
    func forge(_ app: AppBundle, version: String = "0.3.0", build: Int = 3, system: String? = nil, extra: String? = nil) throws {
        try? FileManager.default.removeItem(at: out)
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let version = try #require(AppVersion(version)), archive = out.appending(path: UpdateManifest.archiveName(for: version))
        if let extra { try Data("多的".utf8).write(to: app.url.deletingLastPathComponent().appending(path: extra)) }
        try run("/usr/bin/ditto", ["-c", "-k", "--norsrc", "--noextattr"] + (extra == nil ? ["--keepParent", app.url.path] : [app.url.deletingLastPathComponent().path]) + [archive.path])
        let packed = try Data(contentsOf: archive)
        let bytes = try UpdateManifest(version: version, build: build, minimumSystem: try system.map { try #require(SystemVersion($0)) } ?? app.minimumSystem, size: packed.count, sha256: SHA256.hash(data: packed)).encoded()
        try bytes.write(to: out.appending(path: UpdateManifest.fileName))
        try UpdateManifest.signature(for: bytes, with: secret).write(to: out.appending(path: UpdateManifest.signatureName))
    }
}

/// 确认停下了，并且原因里有这几个字。
private func stops(_ words: String, _ work: () throws -> some Any, sourceLocation: SourceLocation = #_sourceLocation) {
    do { _ = try work(); Issue.record("没有停下：\(words)", sourceLocation: sourceLocation) } catch {
        #expect("\(error)".contains(words), sourceLocation: sourceLocation)
    }
}

@Suite struct 发版之前 {
    @Test func 版本与构建号都升了才放行() throws {
        let sample = try Sample()
        stops("没有比上一个标签 v0.2.0 高") { try sample.repository.ready(keys: sample.keys) }
        try sample.configure(version: "0.1.9", build: 3)
        stops("没有比上一个标签 v0.2.0 高") { try sample.repository.ready(keys: sample.keys) }
        try sample.configure(version: "0.3.0", build: 2)
        stops("构建号 2 没有比 v0.2.0 的 2 高") { try sample.repository.ready(keys: sample.keys) }
        try sample.configure(version: "0.10.0", build: 3)
        #expect(try sample.repository.ready(keys: sample.keys).description == "0.10.0")
    }
    @Test func 工作区不干净或取不到标签就停() throws {
        let sample = try Sample()
        try sample.configure(version: "0.3.0", build: 3)
        let stray = sample.root.appending(path: "没提交的.txt")
        try Data().write(to: stray)
        stops("没提交的改动") { try sample.repository.ready(keys: sample.keys) }
        try FileManager.default.removeItem(at: stray)
        try sample.git("remote", "set-url", "origin", sample.folder.appending(path: "没有").path)
        stops("没能从 origin 取到标签") { try sample.repository.ready(keys: sample.keys) }
    }
    @Test func 没有私钥_没有公钥_写坏了_不是一对都停() throws {
        let sample = try Sample(), other = UpdateKey.text(for: Curve25519.Signing.PrivateKey().publicKey)
        try sample.configure(version: "0.3.0", build: 3)
        stops("运行 scripts/release/make-key") { try sample.repository.ready(keys: MemoryKeys()) }
        for (key, words) in [("", "没有公钥"), ("abc", "写坏了"), (other, "不是一对")] {
            stops(words) { try sample.repository.ready(overrides: ["UPDATE_PUBLIC_KEY=\(key)"], keys: sample.keys) }
        }
        try sample.configure(version: "0.3.0", build: 3, key: "")
        stops("没有公钥") { try sample.repository.ready(keys: sample.keys) }
        // 试打包时公钥由构建参数传，不写进仓库。
        #expect(throws: Never.self) { try sample.repository.ready(overrides: ["UPDATE_PUBLIC_KEY=\(sample.publicKey)"], keys: sample.keys) }
    }
    @Test func 建钥匙只建一次_不覆盖() throws {
        let sample = try Sample(), keys = MemoryKeys()
        stops("不要另建一把") { try sample.repository.createKey(in: keys) }   // 配置里已经有公钥，私钥却不在
        #expect(keys.added == 0)
        try sample.configure(version: "0.3.0", build: 3, key: "")
        let first = try sample.repository.createKey(in: keys), secret = try #require(keys.key)
        #expect(first == UpdateKey.text(for: secret.publicKey) && !first.contains("//") && UpdateKey(first) != nil)
        #expect(try sample.repository.createKey(in: keys) == first && keys.added == 1)
    }
    @Test func 配置按Xcode的写法读() {
        #expect(Repository.value(of: "A", in: "// A = 0\nAB = 1\nA = x=y= // 说明\nA[config=Debug] = 2") == "x=y=")
        #expect(Repository.value(of: "A", in: "A = 1\nA =") == "" && Repository.value(of: "A", in: "B = 1") == nil)
    }
    /// 公钥填错一个字符，发出去的版本就再也收不到更新。
    @Test func 仓库里的公钥要么空着要么能用() throws {
        let root = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../../..").standardized
        let key = try Repository(root: root).configuredKey(), info = try #require(NSDictionary(contentsOf: root.appending(path: "Config/App-Info.plist")))
        #expect(key.isEmpty || UpdateKey(key) != nil)
        #expect(info["PopdoUpdateKey"] as? String == "$(UPDATE_PUBLIC_KEY)")
        #expect(UpdateKey("") == nil)
    }
}

@Suite struct 签名与核对 {
    @Test func 做出来的三个附件通过核对() throws {
        let sample = try Sample()
        try sample.pack()
        #expect(try Set(FileManager.default.contentsOfDirectory(atPath: sample.out.path)) == ["Popdo-0.3.0-arm64.zip", "update.json", "update.json.sig"])
        let manifest = try Checker.check(sample.out)
        #expect(manifest.version.description == "0.3.0" && manifest.build == 3 && manifest.minimumSystem.description == "15.0")
    }
    @Test func 查不过就不留下附件() throws {
        let sample = try Sample(), other = UpdateKey.text(for: Curve25519.Signing.PrivateKey().publicKey)
        try sample.configure(version: "0.3.0", build: 3)
        func sign(_ app: AppBundle, _ keys: MemoryKeys? = nil) throws { try sample.repository.sign(app, into: sample.out, keys: keys ?? sample.keys) }
        try stops("两处不一致") { [app = try sample.app(version: "0.2.0")] in try sign(app) }
        try stops("两处不一致") { [app = try sample.app(build: "2")] in try sign(app) }
        try stops("应用包 里没有公钥") { [app = try sample.app(key: "")] in try sign(app) }
        try stops("不是一对") { [app = try sample.app(key: other)] in try sign(app) }
        try stops("没有更新签名的私钥") { [app = try sample.app()] in try sign(app, MemoryKeys()) }
        #expect(!FileManager.default.fileExists(atPath: sample.out.path))
    }
    @Test func 应用超过体积上限就失败() throws {
        let sample = try Sample()
        // 可执行文件、Info.plist 与签名另占不到 1 MiB。
        try sample.forge(sample.app(filler: 34 << 20))
        #expect(throws: Never.self) { try Checker.check(sample.out) }
        try sample.forge(sample.app(filler: (35 << 20) + 1))
        stops("超过 35 MiB") { try Checker.check(sample.out) }
    }
    /// 清单与签名逐个字节试；压缩包每次都要解开，只挑开头、中间、末尾和随机的几处。
    @Test func 任一附件改一个字节就失败() throws {
        let sample = try Sample()
        try sample.pack()
        for name in [UpdateManifest.fileName, UpdateManifest.signatureName, "Popdo-0.3.0-arm64.zip"] {
            let file = sample.out.appending(path: name), good = try Data(contentsOf: file)
            let places = name.hasSuffix(".zip") ? [0, good.count / 2, good.count - 1] + (0..<12).map { _ in Int.random(in: 0..<good.count) } : Array(good.indices)
            for place in places {
                var changed = good
                changed[place] ^= 1
                try changed.write(to: file)
                #expect(throws: Stop.self, "\(name) 第 \(place) 字节") { try Checker.check(sample.out) }
            }
            try good.write(to: file)
        }
        #expect(throws: Never.self) { try Checker.check(sample.out) }
    }
    @Test func 缺附件或多一个压缩包都失败() throws {
        let sample = try Sample()
        try sample.pack()
        let extra = sample.out.appending(path: "Popdo-0.2.0-arm64.zip")
        try Data().write(to: extra)
        stops("正好有一个") { try Checker.check(sample.out) }
        try FileManager.default.removeItem(at: extra)
        for name in [UpdateManifest.signatureName, UpdateManifest.fileName] {
            try FileManager.default.removeItem(at: sample.out.appending(path: name))
            stops("缺 \(name)") { try Checker.check(sample.out) }
        }
    }
    /// 签名都对，错在应用包本身。
    @Test func 应用包不对也失败() throws {
        let sample = try Sample()
        func check(_ words: String, _ app: AppBundle, version: String = "0.3.0", build: Int = 3, system: String? = nil, extra: String? = nil, sourceLocation: SourceLocation = #_sourceLocation) throws {
            try sample.forge(app, version: version, build: build, system: system, extra: extra)
            stops(words, { try Checker.check(sample.out) }, sourceLocation: sourceLocation)
        }
        try check("应用里没有公钥", sample.app(key: ""))
        try check("应用里的公钥写坏了", sample.app(key: "abc"))
        try check("验签没过", sample.app(key: UpdateKey.text(for: Curve25519.Signing.PrivateKey().publicKey)))
        try check("包里是 local.popdo.other", sample.app(identifier: "local.popdo.other"))
        try check("清单是 local.popdo.app 0.4.0（3）", sample.app(), version: "0.4.0")
        try check("清单是 local.popdo.app 0.3.0（4）", sample.app(), build: 4)
        try check("最低系统是 15.0", sample.app(), system: "14.0")
        try check("不只一个 Popdo.app", sample.app(), extra: "多的.txt")
        try FileManager.default.removeItem(at: sample.folder.appending(path: "products/多的.txt"))
        let broken = try sample.app()
        try Data("改过".utf8).write(to: broken.url.appending(path: "Contents/MacOS/多的"))
        try check("代码签名不完整", broken)
        let linked = try sample.app()
        try FileManager.default.createSymbolicLink(atPath: linked.url.appending(path: "Contents/外面").path, withDestinationPath: "../../..")
        try check("有链接指到外面", linked)
        // 只留 x86_64 的一份。
        let thin = sample.folder.appending(path: "thin").path
        try run("/usr/bin/lipo", ["/usr/bin/true", "-thin", "x86_64", "-output", thin])
        try check("不含 arm64", sample.app(executable: thin))
    }
}
