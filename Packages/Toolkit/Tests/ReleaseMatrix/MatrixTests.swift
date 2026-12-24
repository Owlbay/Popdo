import Contracts
import Foundation
import Hotkeys
import PluginRuntime
@testable import StageCheck
import Testing
import ToolkitTestSupport

let root = (0..<5).reduce(URL(filePath: #filePath)) { url, _ in url.deletingLastPathComponent() }
func inventory() throws -> Inventory { try Inventory(contentsOf: root.appending(path: "Verification/StageReports/combos.json")) }

@Suite struct 组合清单 {
    @Test func 规格里的15个组件与8个插件_编号不重复_推荐配置是7开8关() throws {
        let list = try inventory()
        #expect(list.components.count == 15 && Set(list.components.map(\.id)).count == 15 && Set(list.components.map(\.plugin)).count == 8)
        #expect(list.components.count { $0.isOnByDefault } == 7)
        let modules = list.components.flatMap(\.modules)
        #expect(Set(modules).count == modules.count)
    }
    @Test func 引用的组件_输入都存在_编号唯一() throws {
        let list = try inventory(), ids = Set(list.components.map(\.id)), inputs = Set(list.inputs.map(\.id))
        #expect(inputs.count == list.inputs.count)
        for fixed in list.fixed {
            #expect(Set(fixed.enable).isSubset(of: ids.union([Matrix.recommended])) && inputs.isSuperset(of: fixed.inputs) && !fixed.steps.isEmpty, "\(fixed.id)")
        }
        let combos = Matrix.combos(list, delivered: Set(list.components.flatMap(\.modules)))
        #expect(Set(combos.map(\.id)).count == combos.count)
        // 卡面点名的几种都在，单独构建的写明留下哪些目标。
        for id in ["build.dictation", "build.translate-system", "build.translate-model", "build.translate-deepl", "build.translate-youdao"] {
            #expect(list.fixed.first { $0.id == id }?.keep?.isEmpty == false, "\(id)")
        }
        #expect(list.fixed.contains { $0.id == "load.stress" } && combos.contains { $0.id == Matrix.emptyHost })
        // 9.2 节要分开记录的外接服务：四类各一档，先测配好没调用的空闲。
        let external = list.fixed.filter { $0.id.hasPrefix("external.") }
        #expect(external.map(\.id) == ["external.ocr", "external.translate-model", "external.translate-api", "external.speech"])
        #expect(external.allSatisfy { $0.enable.contains(Matrix.recommended) && $0.steps[0].contains("不调用，先测一次空闲") && $0.steps.last!.contains("再测") })
        for flow in list.flows { #expect(ids.contains(flow.component) && flow.steps.count <= flow.limit, "\(flow.id)") }
    }
    /// 应用测试自己抄了一份，因为它不能读仓库里的文件。
    @Test func 应用测试里抄的清单与这份相同() throws {
        let list = try inventory(), text = try String(contentsOf: root.appending(path: "AppTests/DeliveryTests.swift"), encoding: .utf8)
        let copied = text.matches(of: /(?m)^        "([\w.]+ \w+ (?:on|off) \w+)",$/).map { String($0.1) }
        #expect(copied == list.components.map { "\($0.id) \($0.plugin) \($0.isOnByDefault ? "on" : "off") \($0.modules[0])" })
        #expect(text.contains("shared: Set<ComponentID> = [\(list.shared.map { "\"\($0)\"" }.joined(separator: ", "))]"))
    }
    /// 步数写在数据里，走这几步的测试改名或删掉时要跟着改。
    @Test func 动作步数指向的测试都在() throws {
        let tests = ImportRule.swiftFiles(in: root.appending(path: "AppTests")).map(\.text).joined()
        for name in try inventory().flows.compactMap(\.test) { #expect(tests.contains("func \(name)("), "\(name)") }
    }

    @Test func 只生成已交付的_没交付的写明原因() throws {
        let combos = Matrix.combos(try inventory(), delivered: ["CaptureShot", "CapturePin", "CaptureScroll", "WindowsLayout"])
        func combo(_ id: String) -> Combo? { combos.first { $0.id == id } }
        #expect(combo("recommended")?.enabled == ["capture.shot", "capture.pin"])       // 长截图、窗口布局默认关
        #expect(combo("off") == Combo(id: "off", title: "全部关闭", enabled: []))
        #expect(combos.count { $0.id.hasPrefix("only.") } == 15)
        #expect(combo("only.capture.pin")?.blocked == nil && combo("only.ocr.text")?.blocked == "未交付（P0）" && combo("only.record.gif")?.blocked == "未交付（P2）")
        #expect(combo("plugin.capture")?.enabled == ["capture.shot", "capture.pin", "capture.scroll"] && combo("plugin.search")?.blocked == "未交付")
        #expect(combo("plugin.windows") == nil)                                           // 与 only.windows.layout 是同一回事
        #expect(combo("empty") == Combo(id: "empty", title: "空宿主", enabled: []))
        #expect(combo("preset.pin") == Combo(id: "preset.pin", title: "仅截图贴图", enabled: ["capture.shot", "capture.pin"]) && combo("preset.annotate")?.blocked == "未交付：capture.editor")   // 长截图交付了也不带上
        #expect(combo("external.ocr")?.blocked == "未交付：OCRVision、OCRExternal" && combo("external.speech")?.blocked == "未交付：speech.dictation、SpeechExternal")
        #expect(combo("load.scroll")?.blocked == "要人照步骤操作" && combo("load.scroll")?.enabled == ["capture.shot", "capture.pin", "capture.scroll"])
        #expect(combo("load.stress")?.blocked == "未交付：record.video、record.gif、SearchIndex")
        #expect(combo("load.index")?.blocked == "未交付：SearchIndex")                    // 开着文件搜索不等于有独立索引
        #expect(Matrix.combos(try inventory(), delivered: []).filter { $0.blocked == nil }.map(\.id) == ["off", "empty"])
    }

    @Test func 交付与否从登记代码里读_占位与注释掉的不算() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "ReleaseMatrix-\(UUID().uuidString)"), composition = folder.appending(path: "App/Composition")
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: composition, withIntermediateDirectories: true)
        func write(_ name: String, _ text: String) throws { try text.write(to: composition.appending(path: name), atomically: true, encoding: .utf8) }
        try write("Plugins.swift", "    static let registrations: [Registration] = [\n        .shot, .video,\n        // .pin,\n        .history, .index,\n    ]")
        try write("Shot.swift", "import CaptureShot\nextension Registration { static let shot = Registration(plugin: \"capture\", components: [ShotComponent.self]) }")
        try write("Pin.swift", "import CapturePin\nextension Registration { static let pin = Registration(plugin: \"capture\", components: [PinComponent.self]) }")
        try write("Video.swift", "extension Registration { static let video = Registration() }")
        try write("History.swift", "import ClipboardHistory\nextension Registration {\n    static let history = Registration(\n        plugin: \"clipboard\",\n        components: [HistoryComponent.self])\n}")
        try write("Index.swift", "import SearchIndex\nextension Registration { static let index = Registration(services: { _ in }) }")
        #expect(try Delivery.modules(in: folder) == ["CaptureShot", "ClipboardHistory", "SearchIndex"])
    }

    /// 参数里的偏好要能被应用自己的代码读出来，否则测的还是默认配置。
    @MainActor @Test func 启动参数带的开关与热键_应用读得出来() throws {
        let list = try inventory(), arguments = Matrix.launchArguments(enabling: ["capture.pin"], of: list)
        #expect(arguments.count == 6 && arguments.suffix(2) == ["-host.welcomed", "YES"])
        var domain: [String: Any] = [:]
        for index in stride(from: 0, to: 4, by: 2) {
            domain[String(arguments[index].dropFirst())] = try PropertyListSerialization.propertyList(from: Data(arguments[index + 1].utf8), format: nil)   // 系统解析参数域也是当属性表读
        }
        let vault = PreferenceVault(defaults: try #require(InMemory(domain)))
        var book = try #require(try vault.preferences("host.switches", version: 1).load(SwitchBook.self) { _, _ in throw ActionError.stale })
        #expect(book.enabled == ["capture.pin"] && book.known.count == 15)
        book.adopt(Catalog(host: FakeHostComponent.manifest, plugins: [PluginManifest(id: "capture", title: "截图", components: [ComponentManifest(id: "capture.shot", title: "截图", enabledByDefault: true, actions: [])])]))
        #expect(book.enabled == ["capture.pin"])                                          // 默认开的不会自己打开
        let keys = try vault.preferences("host.hotkeys", version: 1).load([ActionID: HotkeyBinding].self) { _, _ in throw ActionError.stale }
        #expect(keys == ["host.search": HotkeyBinding(Matrix.searchKey)] && vault.damaged.isEmpty)
    }
}
/// 只在内存里的偏好，不经过系统的偏好服务。
private final class InMemory: UserDefaults {
    private let values: [String: Any]
    init?(_ values: [String: Any]) { self.values = values; super.init(suiteName: nil) }
    override func data(forKey name: String) -> Data? { values[name] as? Data }
}

@Suite struct 登记检查 {
    private func component(_ id: ComponentID, _ actions: [ActionID], requires: Set<CapabilityID> = [], provides: Set<CapabilityID> = []) -> ComponentManifest {
        ComponentManifest(id: id, title: id.rawValue, enabledByDefault: true, actions: actions.map { ActionDescriptor(id: $0, title: $0.rawValue, requires: requires) }, provides: provides)
    }
    private func problems(_ plugins: [PluginManifest]) -> [String] {
        RegistrationCheck.problems(in: Catalog(host: FakeHostComponent.manifest, plugins: plugins), capabilities: ["host.clipboard"])
    }
    @Test func 都对时没有问题_组件互相提供的也算() {
        #expect(problems([PluginManifest(id: "a", title: "甲", components: [component("a.x", ["a.go"], requires: ["host.clipboard", "text"])]),
                          PluginManifest(id: "b", title: "乙", components: [component("b.x", ["b.go"], provides: ["text"])])]).isEmpty)
    }
    @Test func 重复的插件_组件_动作都不能通过() {
        let a = component("a.x", ["a.go"])
        #expect(problems([PluginManifest(id: "a", title: "甲", components: [a]), PluginManifest(id: "a", title: "乙", components: [component("b.x", ["b.go"])])]) == ["duplicatePlugin a：乙、甲"])
        #expect(problems([PluginManifest(id: "a", title: "甲", components: [a]), PluginManifest(id: "b", title: "乙", components: [component("a.x", ["b.go"])])]).first?.hasPrefix("duplicateComponent a.x") == true)
        #expect(problems([PluginManifest(id: "a", title: "甲", components: [a]), PluginManifest(id: "b", title: "乙", components: [component("b.x", ["a.go"])])]) == ["duplicateAction a.go：a/a.x、b/b.x"])
    }
    @Test func 依赖没人提供不能通过() {
        #expect(problems([PluginManifest(id: "a", title: "甲", components: [component("a.x", ["a.go"], requires: ["host.clipboard", "ocr.text"])])]) == ["a.x 的 a.go 需要 ocr.text，没有人提供"])
    }
}

@Suite struct 错误导入 {
    private let modules = ["Contracts": "Core/Contracts", "PluginRuntime": "Core/PluginRuntime", "Look": "Shared/Look", "StillCapture": "Services/StillCapture", "Selection": "Services/Selection",
                           "OCRVision": "Plugins/OCR/Vision", "OCRCommon": "Plugins/OCR/Common", "SpeechDictation": "Plugins/Speech/Dictation", "TranslateDeepL": "Plugins/Translate/DeepL", "TranslateYoudao": "Plugins/Translate/Youdao"]
    private let manifest = "        component(\"OCRVision\", path: \"OCR/Vision\", services: [\"OCRCommon\", \"Selection\", \"Look\"]),\n        component(\"TranslateDeepL\", path: \"Translate/DeepL\"),"
    private func bad(_ module: String, _ text: String) -> [String] { ImportRule.violations(of: module, sources: [text], modules: modules, manifest: manifest) }

    @Test func 允许的写法不报() { #expect(bad("OCRVision", "import AppKit\nimport Contracts\nimport OCRCommon\nimport Look\nimport Selection").isEmpty) }
    @Test func 导入别的组件_核心层_原始帧_没声明的服务都不能通过() {
        #expect(bad("OCRVision", "import SpeechDictation\n@testable import PluginRuntime\nimport StillCapture") == ["PluginRuntime", "SpeechDictation", "StillCapture"])
        #expect(bad("TranslateDeepL", "import Look\nimport OCRCommon") == ["Look", "OCRCommon"])
        #expect(bad("TranslateDeepL", "import TranslateYoudao") == ["TranslateYoudao"])   // 厂商适配器互不导入（MOD-05）
        #expect(bad("Selection", "import PluginRuntime") == ["PluginRuntime"] && bad("Contracts", "import Look") == ["Look"])
    }
}

@Suite struct 单独构建 {
    private let modules = ["Look": "Shared/Look", "LiveCapture": "Services/LiveCapture", "CaptureCommon": "Plugins/Capture/Common", "CaptureShot": "Plugins/Capture/Shot", "CapturePin": "Plugins/Capture/Pin",
                           "TranslateCommon": "Plugins/Translate/Common", "TranslateAPI": "Plugins/Translate/API", "TranslateDeepL": "Plugins/Translate/DeepL", "TranslateYoudao": "Plugins/Translate/Youdao"]

    @Test func 留下的插件带着它的公共部分_整个去掉的插件不留() {
        #expect(Cutout.removed(keeping: ["TranslateAPI", "TranslateYoudao"], without: ["LiveCapture"], modules: modules) == ["LiveCapture", "CaptureCommon", "CaptureShot", "CapturePin", "TranslateDeepL"])
    }
    @Test func 清单里去掉目标_连带依赖它的测试目标() {
        let text = """
                    "CaptureShot", "CapturePin",
                    "Look",
                component("CaptureShot", path: "Capture/Shot", services: ["Look"]),
                component("CapturePin", path: "Capture/Pin", services: ["Look"]),
                .target(name: "PinTestSupport", dependencies: ["CapturePin"], path: "Tests/PinTestSupport"),
                tests("CaptureShotTests", ["CaptureShot"]),
                tests("PinFlowTests", ["PinTestSupport"]),
        """
        #expect(Cutout.package(text, without: ["CapturePin"]) == """
                    "CaptureShot",
                    "Look",
                component("CaptureShot", path: "Capture/Shot", services: ["Look"]),
                tests("CaptureShotTests", ["CaptureShot"]),
        """)
    }
    @Test func 登记表去掉名字_名字相近的不受影响() {
        #expect(Cutout.list("[\n    .pin,\n    .pinned, .shot,\n]", without: ["pin", "shot"]) == "[\n    .pinned, \n]")
    }
    @Test func 共用的登记文件只去掉那一家() {
        let text = "import TranslateDeepL\nimport TranslateYoudao\n\n    DeepLVendor(),\n    YoudaoVendor(),"
        #expect(Cutout.registration(text, without: ["TranslateDeepL"], modules: modules) == "import TranslateYoudao\n\n    YoudaoVendor(),")
    }
    /// 拿现在的仓库做一遍，逐个组件都要去得掉（MOD-06）。真正构建见 README 的 cut。
    @Test func 现在的每个组件都只在登记处被提到() throws {
        let files = FileManager.default, parts = ImportRule.modules(in: root.appending(path: "Packages/Toolkit/Sources")).filter { $0.value.hasPrefix("Plugins/") && !$0.value.hasSuffix("/Common") }
        let delivered = try Delivery.modules(in: root)
        #expect(!parts.isEmpty && !delivered.isDisjoint(with: parts.keys))
        for part in parts.keys {
            let copy = files.temporaryDirectory.appending(path: "ReleaseMatrix-\(UUID().uuidString)")
            defer { try? files.removeItem(at: copy) }
            try files.createDirectory(at: copy.appending(path: "Packages/Toolkit"), withIntermediateDirectories: true)
            for path in ["App", "Packages/Toolkit/Package.swift", "Packages/Toolkit/Sources"] { try files.copyItem(at: root.appending(path: path), to: copy.appending(path: path)) }
            #expect(try Cutout.apply([part], to: copy).isEmpty, "\(part)")
            #expect(try !String(contentsOf: copy.appending(path: "Packages/Toolkit/Package.swift"), encoding: .utf8).contains("\"\(part)\""))
            #expect(try Delivery.modules(in: copy).isDisjoint(with: [part]))
            // 只剩占位的还没交付；写了真代码就必须有人登记。
            let isPlaceholder = try files.contentsOfDirectory(atPath: root.appending(path: "Packages/Toolkit/Sources/\(parts[part]!)").path) == ["Placeholder.swift"]
            #expect(isPlaceholder || delivered.contains(part), "\(part)")
        }
    }
}
