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

    /// 改得动全系统输入的写法只许出现在滚动事件服务里（鼠标滚动规格第 1 节）：写错一处，用户的滚轮就可能滚不动。
    /// 向别的应用发按键另外只放行这两个文件：听写插入，与取词的那一次 ⌘C（翻译自动化规格第 1 节）。
    static let insertion = sources.appending(path: "Plugins/Speech/Insert/TextTargetProbe.swift"), copying = app.appending(path: "Shell/System/SelectionProbe.swift")
    /// - Returns: 不该出现却出现了的写法。注释也算，免得有人先写在注释里再打开。
    static func inputCalls(in text: String, isScrollService: Bool, postsKeys: Bool) -> [String] {
        if isScrollService { return [] }
        return (["tapCreate", "tapEnable", "CFMachPort"] + (postsKeys ? [] : ["postToPid"])).filter { text.localizedCaseInsensitiveContains($0) }
    }
    @Test func 系统事件只许出现在滚动事件服务与列出的文件里() throws {
        let home = Self.sources.appending(path: "Services/ScrollEvents"), posters = [Self.insertion, Self.copying]
        #expect(Self.swiftFiles(in: home).contains { $0.text.contains("tapCreate(") })   // 目录写错时不至于空跑
        for file in posters { #expect(try String(contentsOf: file, encoding: .utf8).contains("postToPid("), "\(file.lastPathComponent)") }
        var seen = 0
        for root in [Self.sources, Self.app] {
            let files = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil)?.allObjects as? [URL] ?? []
            for file in files where file.pathExtension == "swift" {
                seen += 1
                let bad = Self.inputCalls(in: try String(contentsOf: file, encoding: .utf8), isScrollService: file.path.hasPrefix(home.path + "/"), postsKeys: posters.contains { $0.standardizedFileURL == file.standardizedFileURL })
                #expect(bad.isEmpty, "\(file.lastPathComponent)：\(bad) 只许出现在 Services/ScrollEvents，postToPid 另可出现在 \(posters.map(\.lastPathComponent))")
            }
        }
        #expect(seen > 100)
    }
    @Test func 系统事件的几种写法都查得出() {
        for (text, call) in [("CGEvent.tapCreate(tap: .cgSessionEventTap", "tapCreate"), ("CGEvent.tapCreateForPid(", "tapCreate"), ("CGEvent.tapEnable(tap: port, enable: true)", "tapEnable"),
                             ("var port: CFMachPort?", "CFMachPort"), ("event.postToPid(pid)", "postToPid")] {
            #expect(Self.inputCalls(in: text, isScrollService: false, postsKeys: false) == [call], "\(text)")
            #expect(Self.inputCalls(in: text, isScrollService: true, postsKeys: false).isEmpty)
        }
        #expect(Self.inputCalls(in: "event.postToPid(pid)", isScrollService: false, postsKeys: true).isEmpty)
        // 放行的文件也只放行发按键这一样。
        for call in ["tapCreate", "tapEnable", "CFMachPort"] { #expect(Self.inputCalls(in: "event.postToPid(pid); \(call)(", isScrollService: false, postsKeys: true) == [call]) }
        #expect(Self.inputCalls(in: "event.post(tap: .cghidEventTap)", isScrollService: false, postsKeys: false).isEmpty)
    }

    /// 能装全局监听的就这三处（快捷键整表规格第 8 节）。多一处，就多一个能看到用户在别的应用里做什么的地方。
    static let monitorHome = "Packages/Toolkit/Sources/Services/CommandHold/ModifierMonitor.swift"
    static let monitorFiles: Set = [monitorHome, "Packages/Toolkit/Sources/Plugins/Windows/Layout/System/PointerEvents.swift", "App/ContentIntake/PanelDismissal.swift"]
    /// 长按 ⌘ 的那个监听不合规矩的地方：掩码只有修饰键变化，不收按键，不用拦截器（KEY-04）。
    static func monitorFaults(in text: String) -> [String] {
        let calls = text.ranges(of: "addGlobalMonitorForEvents").count, narrow = text.ranges(of: "addGlobalMonitorForEvents(matching: .flagsChanged)").count
        return ["keyDown", "keyUp", "tapCreate"].filter { text.localizedCaseInsensitiveContains($0) } + (calls == 1 && narrow == 1 ? [] : ["掩码"])
    }
    @Test func 全局监听只许出现在列出的文件里() throws {
        let root = Self.app.deletingLastPathComponent(), prefix = root.standardizedFileURL.path + "/"
        var found: Set<String> = [], seen = 0
        for directory in [Self.sources, Self.app] {
            let files = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: nil)?.allObjects as? [URL] ?? []
            for file in files where file.pathExtension == "swift" {
                seen += 1
                guard try String(contentsOf: file, encoding: .utf8).contains("addGlobalMonitorForEvents") else { continue }
                let path = file.standardizedFileURL.path
                found.insert(path.hasPrefix(prefix) ? String(path.dropFirst(prefix.count)) : path)
            }
        }
        #expect(seen > 100 && found == Self.monitorFiles)       // 每处都要找得到，目录写错时不至于空跑
        #expect(Self.monitorFaults(in: try String(contentsOf: root.appending(path: Self.monitorHome), encoding: .utf8)) == [])
    }
    @Test func 长按的监听多收一样都查得出() {
        let good = "NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged) {"
        #expect(Self.monitorFaults(in: good) == [])
        #expect(Self.monitorFaults(in: "") == ["掩码"])
        #expect(Self.monitorFaults(in: good + good) == ["掩码"])
        #expect(Self.monitorFaults(in: "NSEvent.addGlobalMonitorForEvents(matching: mask) {") == ["掩码"])
        #expect(Self.monitorFaults(in: "NSEvent.addGlobalMonitorForEvents(matching: [.flagsChanged, .keyDown]) {") == ["keyDown", "掩码"])
        for word in ["keyDown", "keyUp", "tapCreate"] { #expect(Self.monitorFaults(in: good + word) == [word]) }
    }
}
