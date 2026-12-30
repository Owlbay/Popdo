// swift-tools-version: 6.2
import PackageDescription

// 目录即目标：新增一张卡 = 新目录 + targets 一行 + library 里一个名字。
func core(_ name: String, _ deps: [Target.Dependency] = ["Contracts"]) -> Target {
    .target(name: name, dependencies: ["Words"] + deps, path: "Sources/Core/\(name)")
}
func service(_ name: String, _ deps: [Target.Dependency] = []) -> Target {
    .target(name: name, dependencies: ["Words", "Contracts"] + deps, path: "Sources/Services/\(name)")
}
/// 组件只准依赖契约、所需服务、共享外观和本插件公共部分，不得出现别的组件。services 就是它可以导入的全部服务与共享目标，由 DependencyTests 核对。
func component(_ name: String, path: String, services: [Target.Dependency] = [], resources: [Resource]? = nil) -> Target {
    .target(name: name, dependencies: ["Words", "Contracts"] + services, path: "Sources/Plugins/\(path)", resources: resources)
}
func tests(_ name: String, _ deps: [Target.Dependency], resources: [Resource]? = nil) -> Target {
    .testTarget(name: name, dependencies: ["Contracts", "ToolkitTestSupport"] + deps, path: "Tests/\(name)", resources: resources)
}

let package = Package(
    name: "Toolkit",
    defaultLocalization: "zh-Hans",
    platforms: [.macOS(.v15)],
    products: [
        // App 只链接这一个产品，工程文件以后不必再改。
        .library(name: "Toolkit", targets: [
            "Contracts", "CapabilityAccess", "CommandRouting", "PluginRuntime",
            "StillCapture", "Selection",
            "MicrophoneAccess",
            "MenuKeys",
            "SystemKeys",
            "WorkBudget", "ResourcePressure",
            "Words", "AppWords",
            "Look",
            "Hotkeys",
            "ExternalRequests", "RequestReview",
            "Providers",
            "LiveCapture",
            "ScrollEvents",
            "CommandHold",
            "ActivityLedger", "LoginItem", "Updates",
            "KeyDirectory",
            "SearchCommon", "SearchApps", "SearchFiles", "SearchIndex",
            "CaptureCommon",
            "CaptureShot",
            "CaptureEditor",
            "CapturePin",
            "CaptureScroll",
            "ClipboardHistory",
            "OCRCommon", "OCRVision", "OCRQuickCopy", "OCRFormula", "OCRExternal",
            "TranslateCommon", "TranslatePanel", "TranslateSystem", "TranslateModel", "TranslateAPI", "TranslateDeepL", "TranslateYoudao",
            "TranslateGoogle", "TranslateAzure", "TranslateNiu", "TranslateLibre",
            "SpeechCommon", "SpeechDictation", "SpeechInsert", "SpeechExternal",
            "RecordCommon", "RecordVideo", "RecordGIF",
            "WindowsLayout",
            "MouseScroll",
            "ShortcutsMap",
            "PhrasesList",
        ]),
        .executable(name: "popdo-mcp", targets: ["PopdoMCP"]),
        .executable(name: "stagecheck", targets: ["StageCheckTool"]),
        .executable(name: "releasetool", targets: ["ReleaseTool"]),
    ],
    targets: [
        core("Contracts", []),
        core("CapabilityAccess"),
        core("CommandRouting", ["Contracts", "CapabilityAccess"]),
        core("PluginRuntime", ["Contracts", "CapabilityAccess"]),
        // 取字，谁都能用，上面三个写法已统一带上。App 自己的字放在 AppWords 里，只给 App 用。
        .target(name: "Words", path: "Sources/Shared/Words"),
        .target(name: "AppWords", dependencies: ["Words"], path: "Sources/Shared/AppWords"),
        // 共享外观。除 Words 外只用系统框架，不依赖契约，所以不走上面几个写法。
        .target(name: "Look", dependencies: ["Words"], path: "Sources/Shared/Look"),
        service("StillCapture"),
        service("Selection", ["StillCapture", "Look"]),
        service("MicrophoneAccess"),
        service("MenuKeys"),
        service("SystemKeys"),
        core("Hotkeys"),
        service("ExternalRequests"),
        // 发送确认框。用到它的只有 App 的登记，组件经 ExternalRequests 弹出。
        .target(name: "RequestReview", dependencies: ["Words", "Contracts", "ExternalRequests", "Look"], path: "Sources/Shared/RequestReview"),
        core("WorkBudget"),
        service("ResourcePressure"),
        service("Providers", ["ExternalRequests"]),
        service("LiveCapture", ["Look", "StillCapture", "MicrophoneAccess"]),
        service("ScrollEvents"),
        service("CommandHold"),
        core("ActivityLedger"),
        service("LoginItem"),
        service("Updates"),
        service("KeyDirectory", ["SystemKeys", "MenuKeys"]),
        component("SearchCommon", path: "Search/Common", services: ["Look"]),
        component("SearchApps", path: "Search/Apps", services: ["SearchCommon", "Look"]),
        component("SearchFiles", path: "Search/Files", services: ["SearchCommon", "Look"]),
        component("SearchIndex", path: "Search/Index", services: ["SearchCommon", "Look"]),
        component("CaptureCommon", path: "Capture/Common", services: ["Look"]),
        component("CaptureShot", path: "Capture/Shot", services: ["Selection", "Look"]),
        component("CaptureEditor", path: "Capture/Editor", services: ["CaptureCommon", "Look"]),
        component("CapturePin", path: "Capture/Pin", services: ["Look"]),
        component("CaptureScroll", path: "Capture/Scroll", services: ["CaptureCommon", "LiveCapture", "Look"]),
        component("ClipboardHistory", path: "Clipboard/History", services: ["Look"]),
        component("OCRCommon", path: "OCR/Common"),
        component("OCRVision", path: "OCR/Vision", services: ["OCRCommon", "Selection", "Look"]),
        // 取字这一行不得出现 ExternalRequests：依赖检查凭它证明取字发不了网（QCK-06）。
        component("OCRQuickCopy", path: "OCR/QuickCopy", services: ["OCRCommon", "Selection", "Look"]),
        // 公式模型的结构与词表，编译好的原样拷进去；权重用到时才下载。出处与转换办法见 specs/ocr-formula。
        component("OCRFormula", path: "OCR/Formula", services: ["OCRCommon", "Updates"], resources: [.copy("Model")]),
        component("OCRExternal", path: "OCR/External", services: ["OCRCommon", "ExternalRequests", "Providers"]),
        component("TranslateCommon", path: "Translate/Common"),
        component("TranslatePanel", path: "Translate/Panel", services: ["TranslateCommon", "Selection", "Look"]),
        component("TranslateSystem", path: "Translate/System", services: ["TranslateCommon", "Look"]),
        component("TranslateModel", path: "Translate/Model", services: ["TranslateCommon", "ExternalRequests", "Providers"]),
        component("TranslateAPI", path: "Translate/API", services: ["TranslateCommon", "ExternalRequests", "Providers"]),
        component("TranslateDeepL", path: "Translate/DeepL", services: ["TranslateCommon"]),
        component("TranslateYoudao", path: "Translate/Youdao", services: ["TranslateCommon"]),
        component("TranslateGoogle", path: "Translate/Google", services: ["TranslateCommon"]),
        component("TranslateAzure", path: "Translate/Azure", services: ["TranslateCommon"]),
        component("TranslateNiu", path: "Translate/Niu", services: ["TranslateCommon"]),
        component("TranslateLibre", path: "Translate/Libre", services: ["TranslateCommon"]),
        component("SpeechCommon", path: "Speech/Common"),
        component("SpeechDictation", path: "Speech/Dictation", services: ["SpeechCommon", "MicrophoneAccess", "Look"]),
        component("SpeechInsert", path: "Speech/Insert", services: ["SpeechCommon"]),
        component("SpeechExternal", path: "Speech/External", services: ["SpeechCommon", "ExternalRequests", "Providers"]),
        component("RecordCommon", path: "Record/Common", services: ["LiveCapture", "Look"]),
        component("RecordVideo", path: "Record/Video", services: ["RecordCommon", "LiveCapture", "Look"]),
        component("RecordGIF", path: "Record/GIF", services: ["RecordCommon", "LiveCapture", "Look"]),
        component("WindowsLayout", path: "Windows/Layout", services: ["Look"]),
        component("MouseScroll", path: "Mouse/Scroll", services: ["ScrollEvents", "Look"]),
        component("ShortcutsMap", path: "Shortcuts/Map", services: ["KeyDirectory", "CommandHold", "Look"]),
        component("PhrasesList", path: "Phrases/List", services: ["Look"]),
        .executableTarget(name: "PopdoMCP",
                          dependencies: ["Contracts", "PluginRuntime", "SearchCommon", "SearchFiles", "SearchIndex", "OCRCommon", "OCRVision"],
                          path: "Tools/PopdoMCP"),
        // 测试替身。不列入 products，App 链接不到。
        .target(name: "ToolkitTestSupport", dependencies: [
            "Contracts", "CapabilityAccess", "CommandRouting", "PluginRuntime",
            "StillCapture", "Selection",
            "MicrophoneAccess",
            "Hotkeys",
            "ExternalRequests",
            "WorkBudget",
            "Providers",
            "LiveCapture",
            "ScrollEvents",
            "LoginItem",
            "Look",
        ], path: "Sources/TestSupport"),
        // 插件自己的替身，几个测试目标共用。ToolkitTestSupport 不依赖任何插件，所以另放。
        .target(name: "OCRTestSupport", dependencies: ["Contracts", "ToolkitTestSupport", "OCRCommon"], path: "Tests/OCRTestSupport"),
        .target(name: "TranslateTestSupport", dependencies: ["Contracts", "ToolkitTestSupport", "TranslateCommon"], path: "Tests/TranslateTestSupport"),
        tests("ContractsTests", ["StageCheck", "Words"]),
        tests("CommandRoutingTests", ["CapabilityAccess", "CommandRouting"]),
        tests("PluginRuntimeTests", ["PluginRuntime"]),
        tests("WordsTests", ["Words"]),
        tests("LookTests", ["Look"]),
        tests("StillCaptureTests", ["StillCapture"]),
        tests("SelectionTests", ["StillCapture", "Selection"]),
        // 选区附属卡（F12）：选区层照常排版、收按键，只是不上屏，随时能跑。
        tests("SelectionAccessoryTests", ["CaptureShot", "StillCapture", "Selection", "Look"]),
        tests("MicrophoneAccessTests", ["MicrophoneAccess"]),
        tests("MenuKeysTests", ["MenuKeys"]),
        tests("SystemKeysTests", ["SystemKeys", "Hotkeys"]),
        tests("HotkeysTests", ["Hotkeys", "HotkeyHolder"]),
        // 只用内存里的注册表，不向系统注册，随时能跑。
        tests("HotkeyCenterTests", ["Hotkeys", "StillCapture"]),
        // 只供 HotkeysTests 启动的另一个进程，扮演占用组合键的别的应用。
        .executableTarget(name: "HotkeyHolder", path: "Tests/HotkeyHolder"),
        tests("ExternalRequestsTests", ["ExternalRequests"]),
        tests("RequestReviewTests", ["ExternalRequests", "RequestReview"]),
        tests("WorkBudgetTests", ["WorkBudget"]),
        tests("ResourcePressureTests", ["ResourcePressure"]),
        tests("ProvidersTests", ["ExternalRequests", "Providers"]),
        tests("CaptureShotTests", ["CaptureShot", "StillCapture", "Selection"]),
        tests("CaptureEditorTests", ["CaptureEditor"]),
        // 编辑窗口里不必显示窗口就能查的部分，随时能跑。
        tests("EditorOffscreenTests", ["CaptureEditor", "CaptureCommon", "Look"]),
        tests("CapturePinTests", ["CapturePin"]),
        // 贴图里拉着幕布、不上屏幕就能查的部分，随时能跑。
        tests("PinOffscreenTests", ["CapturePin"]),
        // 分阶段检查（T07）：统计与报告、在应用之外采样的命令行工具、它们的测试。应用链接不到。
        .target(name: "StageCheck", dependencies: ["Contracts"], path: "Tests/StageCheck"),
        .executableTarget(name: "StageCheckTool", dependencies: ["StageCheck"], path: "Tests/StageCheckTool"),
        tests("ReleaseMatrix", ["StageCheck", "PluginRuntime", "Hotkeys"]),
        // 三个真实组件放在一起只有这一处。去掉任一组件时连同这一行删掉。
        tests("CaptureFlowTests", ["CaptureShot", "CaptureEditor", "CapturePin", "Hotkeys"]),
        tests("LiveCaptureTests", ["LiveCapture", "StillCapture", "MicrophoneAccess", "Look"]),
        // 拦截器、授权答复、时刻全是替身，事件只在内存里造，不投递，随时能跑。
        tests("ScrollEventsTests", ["ScrollEvents"]),
        // 修饰键、上次输入、时钟、定时器全是替身，不装真的监听，随时能跑。
        tests("CommandHoldTests", ["CommandHold"]),
        tests("ActivityLedgerTests", ["ActivityLedger"]),
        tests("LoginItemTests", ["LoginItem", "Words"]),
        tests("UpdatesTests", ["Updates"]),
        // 发版用的命令行工具（scripts/release），清单与验签跟应用用同一份。应用链接不到。
        .executableTarget(name: "ReleaseTool", dependencies: ["Updates"], path: "Tests/ReleaseTool"),
        tests("ReleaseToolTests", ["ReleaseTool", "Updates"]),
        tests("KeyDirectoryTests", ["KeyDirectory", "SystemKeys", "MenuKeys"]),
        tests("SearchCommonTests", ["SearchCommon", "Look"]),
        tests("SearchAppsTests", ["SearchApps", "SearchCommon", "Look"]),
        tests("SearchFilesTests", ["SearchFiles", "SearchCommon", "Look"]),
        tests("SearchIndexTests", ["SearchIndex", "SearchCommon"]),
        // 同上：拼在一起的只有这一处。
        tests("SearchFlowTests", ["SearchCommon", "SearchApps", "SearchFiles", "SearchIndex"]),
        tests("CaptureCommonTests", ["CaptureCommon", "Look"]),
        tests("CaptureScrollTests", ["CaptureScroll", "CaptureCommon", "LiveCapture", "Look"]),
        // 长截图里不必显示窗口就能查的部分：拼接规则、分块、概览栏，随时能跑。
        tests("ScrollOffscreenTests", ["CaptureScroll", "CaptureCommon", "WorkBudget", "LiveCapture", "Look"]),
        // 规则与存储随时能跑；要建组件实例的另放。
        tests("ClipboardHistoryTests", ["ClipboardHistory"]),
        tests("ClipboardHistoryComponentTests", ["ClipboardHistory", "Look"]),
        tests("OCRCommonTests", ["OCRCommon", "OCRTestSupport"]),
        tests("OCRVisionTests", ["OCRVision", "OCRCommon", "OCRTestSupport", "Selection", "Look"]),
        tests("OCRQuickCopyTests", ["OCRQuickCopy", "OCRCommon", "OCRTestSupport", "Selection", "Look"]),
        tests("OCRFormulaTests", ["OCRFormula", "OCRCommon", "Updates"], resources: [.copy("Pictures"), .copy("Weights")]),
        tests("OCRExternalTests", ["OCRExternal", "OCRCommon", "OCRTestSupport", "ExternalRequests", "Providers"]),
        // 同上：拼在一起的只有这一处。
        tests("OCRFlowTests", ["OCRCommon", "OCRVision", "OCRQuickCopy", "OCRExternal", "OCRTestSupport", "Selection", "ExternalRequests", "Providers"]),
        tests("TranslateCommonTests", ["TranslateCommon", "TranslateTestSupport", "Words"]),
        tests("TranslatePanelTests", ["TranslatePanel", "TranslateCommon", "TranslateTestSupport", "Selection", "Look", "Words"]),
        // 会造出面板组件实例的几条：组件默认会开真窗口，与只碰状态和离屏视图的分开放。
        tests("TranslatePanelComponentTests", ["TranslatePanel", "TranslateCommon", "TranslateTestSupport"]),
        tests("TranslateSystemTests", ["TranslateSystem", "TranslateCommon", "TranslateTestSupport"]),
        tests("TranslateModelTests", ["TranslateModel", "TranslatePanel", "TranslateCommon", "TranslateTestSupport", "ExternalRequests", "Providers"]),
        tests("TranslateAPITests", ["TranslateAPI", "TranslatePanel", "TranslateCommon", "TranslateTestSupport", "ExternalRequests", "Providers"]),
        tests("TranslateDeepLTests", ["TranslateDeepL", "TranslateAPI", "TranslateCommon", "TranslateTestSupport", "ExternalRequests", "Providers"]),
        tests("TranslateYoudaoTests", ["TranslateYoudao", "TranslateAPI", "TranslatePanel", "TranslateCommon", "TranslateTestSupport", "ExternalRequests", "Providers"]),
        tests("TranslateGoogleTests", ["TranslateGoogle", "TranslateAPI", "TranslatePanel", "TranslateCommon", "TranslateTestSupport", "ExternalRequests", "Providers"]),
        tests("TranslateAzureTests", ["TranslateAzure", "TranslateAPI", "TranslatePanel", "TranslateCommon", "TranslateTestSupport", "ExternalRequests", "Providers"]),
        tests("TranslateNiuTests", ["TranslateNiu", "TranslateAPI", "TranslatePanel", "TranslateCommon", "TranslateTestSupport", "ExternalRequests", "Providers"]),
        tests("TranslateLibreTests", ["TranslateLibre", "TranslateAPI", "TranslatePanel", "TranslateCommon", "TranslateTestSupport", "ExternalRequests", "Providers"]),
        // 几家真实厂商、几个引擎拼在一起的只有这一处。
        tests("TranslateFlowTests", ["TranslateDeepL", "TranslateYoudao", "TranslateGoogle", "TranslateAzure", "TranslateNiu", "TranslateLibre", "TranslateAPI", "TranslateModel", "TranslateSystem", "TranslatePanel", "TranslateCommon",
                                     "TranslateTestSupport", "ExternalRequests", "Providers", "RequestReview", "Look", "Words"]),
        tests("SpeechCommonTests", ["SpeechCommon"]),
        tests("SpeechDictationTests", ["SpeechDictation", "SpeechCommon", "MicrophoneAccess", "Look", "Hotkeys", "Words"]),
        tests("SpeechInsertTests", ["SpeechInsert", "SpeechCommon"]),
        tests("SpeechExternalTests", ["SpeechExternal", "SpeechDictation", "SpeechCommon", "MicrophoneAccess", "ExternalRequests", "Providers"]),
        tests("RecordCommonTests", ["RecordCommon", "LiveCapture", "Look"]),
        tests("RecordVideoTests", ["RecordVideo", "RecordCommon", "LiveCapture", "Look"]),
        tests("RecordGIFTests", ["RecordGIF", "RecordCommon", "LiveCapture", "Look"]),
        // 同上：录屏与动图拼在一起的只有这一处。
        tests("RecordFlowTests", ["RecordVideo", "RecordGIF", "RecordCommon", "LiveCapture"]),
        tests("WindowsLayoutTests", ["WindowsLayout", "Look", "Hotkeys"]),
        tests("MouseScrollTests", ["MouseScroll", "ScrollEvents", "Look"]),
        tests("ShortcutsMapTests", ["ShortcutsMap", "KeyDirectory", "CommandHold", "SystemKeys", "Look", "Words"]),
        tests("PhrasesListTests", ["PhrasesList"]),
    ],
    swiftLanguageModes: [.v6]
)
