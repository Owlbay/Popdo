import Foundation
import StageCheck
import Testing

/// 依赖方向（MOD-06）。SwiftPM 默认不报越界导入，`--explicit-target-dependency-import-check error`
/// 只在干净构建时拦得住，增量构建和 Xcode 构建都会放过，所以用源码检查。
@Suite struct 依赖方向 {
    static let package = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    static let sources = package.appending(path: "Sources")
    static let app = package.deletingLastPathComponent().deletingLastPathComponent().appending(path: "App")
    /// 规则本身在 StageCheck.ImportRule，阶段检查也用同一份。
    static let modules = ImportRule.modules(in: sources)
    static func swiftFiles(in directory: URL) -> [(name: String, text: String)] { ImportRule.swiftFiles(in: directory) }
    static func imports(of text: String) -> Set<String> { ImportRule.imports(of: text) }

    @Test func 导入解析认得各种写法() {
        let text = "import A\n@testable import B\n@preconcurrency public import C\n  import D\n// import E\nlet important = 1"
        #expect(Self.imports(of: text) == ["A", "B", "C", "D"])
    }

    @Test func 各层只依赖允许的层() throws {
        #expect(Self.modules["Contracts"] != nil)                       // 目录写错时不至于空跑
        let manifest = try String(contentsOf: Self.package.appending(path: "Package.swift"), encoding: .utf8)
        for (module, path) in Self.modules {
            let bad = ImportRule.violations(of: module, sources: Self.swiftFiles(in: Self.sources.appending(path: path)).map(\.text), modules: Self.modules, manifest: manifest)
            #expect(bad.isEmpty, "\(path) 不得导入 \(bad)")
        }
    }

    @Test func 取字谁都能用_App的字只给App() {
        func allows(_ module: String, _ used: String) -> Bool { ImportRule.allows(module, importing: used, modules: Self.modules, manifest: "") }
        for module in Self.modules.keys {
            #expect(allows(module, "Words"), "\(module)")
            if module != "AppWords" { #expect(!allows(module, "AppWords"), "\(module)") }
        }
        for module in ["Words", "AppWords"] { #expect(!allows(module, "Look") && !allows(module, "Contracts")) }
        // App 直接导入 Words 的话，tr 会去主程序包里找表。
        for file in Self.swiftFiles(in: Self.app) { #expect(!Self.imports(of: file.text).contains("Words"), "\(file.name)：改用 AppWords") }
    }

    /// 选区服务也用它，它一旦依赖别的目标就可能绕成环。
    @Test func 外观目标除取字外不依赖本仓库() {
        let files = Self.swiftFiles(in: Self.sources.appending(path: "Shared/Look"))
        #expect(!files.isEmpty)
        for file in files { #expect(Self.imports(of: file.text).subtracting(["Words"]).isDisjoint(with: Self.modules.keys), "\(file.name)：Look 只用系统框架与 Words") }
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
