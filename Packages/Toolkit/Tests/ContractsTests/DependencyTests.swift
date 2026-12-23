import Foundation
import Testing

/// 依赖方向（MOD-06）。SwiftPM 默认不报越界导入，`--explicit-target-dependency-import-check error`
/// 只在干净构建时拦得住，增量构建和 Xcode 构建都会放过，所以用源码检查。
@Suite struct 依赖方向 {
    static let package = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    static let sources = package.appending(path: "Sources")
    static let app = package.deletingLastPathComponent().deletingLastPathComponent().appending(path: "App")
    /// 本包模块名 → 相对 Sources 的目录。组件模块名 = 插件目录名 + 组件目录名。
    static let modules: [String: String] = {
        var found: [String: String] = [:]
        for layer in ["Core", "Services", "Shared"] {
            for name in children(layer) { found[name] = "\(layer)/\(name)" }
        }
        for plugin in children("Plugins") { for name in children("Plugins/\(plugin)") { found[plugin + name] = "Plugins/\(plugin)/\(name)" } }
        return found
    }()
    static func children(_ path: String) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: sources.appending(path: path).path)) ?? []).filter { !$0.hasPrefix(".") }
    }
    static func swiftFiles(in directory: URL) -> [(name: String, text: String)] {
        let files = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: nil)?.allObjects as? [URL] ?? []
        return files.filter { $0.pathExtension == "swift" }
            .compactMap { url in (try? String(contentsOf: url, encoding: .utf8)).map { (url.lastPathComponent, $0) } }
    }
    static func imports(of text: String) -> Set<String> {
        Set(text.matches(of: /(?m)^\s*(?:@\w+(?:\(\w+\))?\s+)*(?:(?:public|package|internal|private|fileprivate)\s+)?import\s+(\w+)/).map { String($0.1) })
    }

    @Test func 导入解析认得各种写法() {
        let text = "import A\n@testable import B\n@preconcurrency public import C\n  import D\n// import E\nlet important = 1"
        #expect(Self.imports(of: text) == ["A", "B", "C", "D"])
    }

    @Test func 各层只依赖允许的层() throws {
        #expect(Self.modules["Contracts"] != nil)                       // 目录写错时不至于空跑
        let manifest = try String(contentsOf: Self.package.appending(path: "Package.swift"), encoding: .utf8).split(separator: "\n")
        for (module, path) in Self.modules {
            let used = Self.swiftFiles(in: Self.sources.appending(path: path)).reduce(into: Set()) { $0.formUnion(Self.imports(of: $1.text)) }
            for used in used where used != module {
                guard let target = Self.modules[used] else { continue }   // 系统框架
                let allowed = if path.hasPrefix("Core/") { target.hasPrefix("Core/") && module != "Contracts" }
                    else if path.hasPrefix("Services/") { used == "Contracts" || used == "Look" || target.hasPrefix("Services/") }
                    else if path.hasPrefix("Shared/") { used == "Contracts" || target.hasPrefix("Services/") || target.hasPrefix("Shared/") }
                    // 组件：契约、同插件的 Common，以及在 Package.swift 里为它声明过的服务。原始帧只给选区服务。
                    else if used == "Contracts" { true }
                    else if target.hasSuffix("/Common") { target.split(separator: "/")[1] == path.split(separator: "/")[1] }
                    else { !target.hasPrefix("Core/") && !target.hasPrefix("Plugins/") && used != "StillCapture"
                        && manifest.contains { $0.contains("component(\"\(module)\"") && $0.contains("\"\(used)\"") } }
                #expect(allowed, "\(path) 不得导入 \(used)")
            }
        }
    }

    /// 选区服务也用它，它一旦依赖别的目标就可能绕成环。
    @Test func 外观目标不依赖本仓库() {
        let files = Self.swiftFiles(in: Self.sources.appending(path: "Shared/Look"))
        #expect(!files.isEmpty)
        for file in files { #expect(Self.imports(of: file.text).isDisjoint(with: Self.modules.keys), "\(file.name)：Look 只用系统框架") }
    }

    /// 在主线程任务里开嵌套模态循环，所有 `@MainActor` 任务都会停住：停用、宽限计时、保存写回全部不动。
    @Test func 不使用阻塞式弹窗() {
        for file in Self.swiftFiles(in: Self.sources) + Self.swiftFiles(in: Self.app) {
            #expect(!file.text.contains(".runModal("), "\(file.name)：改用 Prompt")
        }
    }

    /// 礼貌版激活常被系统忽略，还会作废尚未生效的强制激活，混进一处就可能让窗口拿不到键盘。
    @Test func 激活本应用只走一处() {
        let files = Self.swiftFiles(in: Self.sources) + Self.swiftFiles(in: Self.app)
        #expect(files.contains { $0.name == "Foreground.swift" && $0.text.contains("activate(ignoringOtherApps: true)") })
        for file in files where file.name != "Foreground.swift" {
            #expect(!file.text.contains("NSApp.activate(") && !file.text.contains("activate(ignoringOtherApps"), "\(file.name)：改用 NSApp.comeForward()")
        }
    }
}
