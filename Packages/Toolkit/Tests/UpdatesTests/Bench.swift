import CryptoKit
import Foundation
import Synchronization
import Testing
@testable import Updates

/// 用完就删的临时目录。
final class Scratch: Sendable {
    let url = FileManager.default.temporaryDirectory.appending(path: "updates-test-\(UUID().uuidString)").resolvingSymlinksInPath()
    init() throws { try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true) }
    deinit { try? FileManager.default.removeItem(at: url) }
    /// 更新用的目录里还剩什么。
    var leftovers: [String] { (try? FileManager.default.subpathsOfDirectory(atPath: url.appending(path: "Updates").path)) ?? [] }
}

/// 系统自带的工具，只在临时目录里用。
@discardableResult func tool(_ path: String, _ arguments: String...) throws -> Int32 {
    let process = Process()
    process.executableURL = URL(filePath: path); process.arguments = arguments
    process.standardOutput = FileHandle.nullDevice; process.standardError = FileHandle.nullDevice
    try process.run(); process.waitUntilExit()
    return process.terminationStatus
}

/// 假的应用包：可执行文件是系统的 `true`，重新做一次 ad hoc 签名，不碰钥匙串。从不运行它。
enum FakeApp {
    static func make(in folder: URL, version: String = "0.3.0", build: String = "3", identifier: String = "local.popdo.app", signs: Bool = true, prepare: (URL) throws -> Void = { _ in }) throws -> URL {
        let app = folder.appending(path: "Popdo.app"), contents = app.appending(path: "Contents"), files = FileManager.default
        for name in ["MacOS", "Resources"] { try files.createDirectory(at: contents.appending(path: name), withIntermediateDirectories: true) }
        let info = ["CFBundleIdentifier": identifier, "CFBundleShortVersionString": version, "CFBundleVersion": build, "CFBundleExecutable": "Popdo", "CFBundlePackageType": "APPL"]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0).write(to: contents.appending(path: "Info.plist"))
        try files.copyItem(atPath: "/usr/bin/true", toPath: contents.appending(path: "MacOS/Popdo").path)
        try Data(String(repeating: "资源", count: 5000).utf8).write(to: contents.appending(path: "Resources/字.txt"))
        try prepare(app)
        if signs { try #require(try tool("/usr/bin/codesign", "--force", "--sign", "-", app.path) == 0) }
        return app
    }
    static func zip(_ app: URL) throws -> Data {
        let place = app.deletingLastPathComponent().appending(path: "\(UUID().uuidString).zip")
        try #require(try tool("/usr/bin/ditto", "-c", "-k", "--keepParent", app.path, place.path) == 0)
        return try Data(contentsOf: place)
    }
    /// 做一次签名要零点几秒，都用这一份。
    static let good: Data = {
        do { let scratch = try Scratch(); return try zip(make(in: scratch.url)) } catch { fatalError("做不出假的应用包：\(error)") }
    }()
}

/// 不联网的出口：地址对应一段字节或一个错误，记下问过哪些。
final class FakeTransport: UpdateTransport {
    enum Answer: Sendable { case data(Data), error(any Error), hang }
    private struct State { var answers: [URL: Answer] = [:], asked: [URL] = [], waited: [Bool] = [], ended = 0 }
    private let state = Mutex(State())
    var asked: [URL] { state.withLock { $0.asked } }
    /// 每一次请求等不等网络，次序同 `asked`。
    var waited: [Bool] { state.withLock { $0.waited } }
    var ended: Int { state.withLock { $0.ended } }
    subscript(url: URL) -> Answer? {
        get { state.withLock { $0.answers[url] } }
        set { state.withLock { $0.answers[url] = newValue } }
    }
    func get(_ url: URL, limit: Int, waitsForNetwork: Bool, receive: @escaping @Sendable (Data) throws -> Void) async throws {
        let answer = state.withLock { $0.asked.append(url); $0.waited.append(waitsForNetwork); return $0.answers[url] }
        defer { state.withLock { $0.ended += 1 } }
        switch answer {
        case .data(let data):
            var rest = data[...], count = 0
            while !rest.isEmpty {
                try Task.checkCancellation()
                let piece = Data(rest.prefix(1000))
                count += piece.count
                guard count <= limit else { throw UpdateError.tooLarge }
                try receive(piece)
                rest = rest.dropFirst(1000)
            }
        case .error(let error): throw error
        case .hang:
            try receive(Data([0x50]))
            try await Task.sleep(for: .seconds(600))
        case nil: throw UpdateError.status(404)
        }
    }
}

/// 一次发布：三个附件和发布列表，签名钥匙现场生成。
struct FakeRelease {
    static let list = UpdateRepository.popdo.list
    let secret = Curve25519.Signing.PrivateKey(), transport = FakeTransport(), scratch: Scratch, version: AppVersion
    var key: UpdateKey { UpdateKey(UpdateKey.text(for: secret.publicKey))! }
    func address(_ name: String) -> URL { URL(string: "https://github.com/Owlbay/Popdo/releases/download/v\(version)/\(name)")! }
    var archive: URL { address(UpdateManifest.archiveName(for: version)) }
    var manifest: URL { address(UpdateManifest.fileName) }
    var signature: URL { address(UpdateManifest.signatureName) }

    init(_ version: String = "0.3.0", zip: Data = FakeApp.good) throws {
        self.version = try #require(AppVersion(version)); scratch = try Scratch()
        try publish(zip)
        try publishList()
    }
    /// - Parameter served: 实际给出的压缩包，不给就是清单说的那一份。
    func publish(_ zip: Data, served: Data? = nil, version: String? = nil, build: Int = 3, system: String = "15.0") throws {
        let made = UpdateManifest(version: try #require(AppVersion(version ?? self.version.description)), build: build, minimumSystem: try #require(SystemVersion(system)), size: zip.count, sha256: SHA256.hash(data: zip))
        let bytes = try made.encoded()
        transport[manifest] = .data(bytes)
        transport[signature] = .data(try UpdateManifest.signature(for: bytes, with: secret))
        transport[archive] = .data(served ?? zip)
    }
    func publishList() throws {
        let assets = [archive, manifest, signature].map { ["name": $0.lastPathComponent, "state": "uploaded", "size": 7, "browser_download_url": $0.absoluteString] as [String: Any] }
        transport[Self.list] = .data(try JSONSerialization.data(withJSONObject: [["tag_name": "v\(version)", "html_url": "https://github.com/Owlbay/Popdo/releases/tag/v\(version)", "draft": false, "prerelease": true, "assets": assets]]))
    }
    func updater(current: String = "0.2.0", build: Int = 2, hasKey: Bool = true, free: @escaping @Sendable () -> Int? = { nil }) throws -> Updater {
        Updater(current: try #require(AppVersion(current)), build: build, key: hasKey ? key : nil, system: try #require(SystemVersion("15.0")), caches: scratch.url, transport: transport) { _ in free() }
    }
}

/// 手写的 zip，能写出正常工具不肯写的东西。都不压缩。
func rawZip(_ entries: [(name: String, mode: Int, body: String)]) -> Data {
    /// 每项是数值和它占几个字节，低位在前。
    func le(_ fields: [(value: Int, size: Int)]) -> Data { Data(fields.flatMap { field in (0..<field.size).map { UInt8(truncatingIfNeeded: field.value >> (8 * $0)) } }) }
    var files = Data(), index = Data()
    for entry in entries {
        let name = Data(entry.name.utf8), body = Data(entry.body.utf8), start = files.count
        files += le([(0x0403_4B50, 4), (20, 2), (0, 2), (0, 2), (0, 4), (0, 4), (body.count, 4), (body.count, 4), (name.count, 2), (0, 2)])
        files += name
        files += body
        index += le([(0x0201_4B50, 4), (0x0314, 2), (20, 2), (0, 2), (0, 2), (0, 4), (0, 4), (body.count, 4), (body.count, 4), (name.count, 2), (0, 2), (0, 2), (0, 2), (0, 2), (entry.mode << 16, 4), (start, 4)])
        index += name
    }
    return files + index + le([(0x0605_4B50, 4), (0, 4), (entries.count, 2), (entries.count, 2), (index.count, 4), (files.count, 4), (0, 2)])
}

/// 等到成立，机器忙时也够久。
@MainActor func waits(_ condition: @MainActor () -> Bool) async -> Bool {
    for _ in 0..<20_000 { if condition() { return true }; try? await Task.sleep(for: .milliseconds(1)) }
    return condition()
}
