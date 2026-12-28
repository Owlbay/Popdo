import Foundation

/// 发版脚本用的命令行工具，由 `scripts/release` 里的脚本调用。不发布、不推送、不启动应用。
@main enum ReleaseTool {
    static let usage = "由 scripts/release 里的脚本调用：make-key <仓库> | ready <仓库> [名字=值…] | sign <仓库> <Popdo.app> <目录> | check <目录>"

    static func main() {
        do { try start(Array(CommandLine.arguments.dropFirst())) } catch {
            say("停下：\(error)")
            exit(1)
        }
    }
    static func start(_ arguments: [String]) throws {
        func folder(_ index: Int) -> URL { URL(filePath: arguments[index]) }
        switch (arguments.first, arguments.count) {
        case ("make-key", 2): print(try Repository(root: folder(1)).createKey(in: keychain()))
        case ("ready", 2...): print(try Repository(root: folder(1)).ready(overrides: Array(arguments[2...]), keys: keychain()))
        case ("sign", 4): try Repository(root: folder(1)).sign(AppBundle(folder(2)), into: folder(3), keys: keychain())
        case ("check", 2):
            let manifest = try Checker.check(folder(1))
            print("通过：Popdo \(manifest.version)（\(manifest.build)），需要 macOS \(manifest.minimumSystem)，\(manifest.size) 字节")
            print("\(manifest.archive) 的 SHA-256：\(manifest.sha256.map { String(format: "%02x", $0) }.joined())")
        default: throw Stop(usage)
        }
    }
    /// 平时是登录钥匙串。试这套脚本时用 POPDO_RELEASE_KEYCHAIN 指到一个临时的钥匙串文件，它只是路径。
    private static func keychain() throws -> KeychainFile {
        if let path = ProcessInfo.processInfo.environment["POPDO_RELEASE_KEYCHAIN"] { return try KeychainFile(path, asks: false) }
        return try KeychainFile(KeychainFile.login, asks: true)
    }
}
