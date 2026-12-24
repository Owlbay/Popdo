// swift-tools-version: 6.2
import PackageDescription

// 目录即目标：新增一张卡 = 新目录 + targets 一行 + library 里一个名字。
func core(_ name: String, _ deps: [Target.Dependency] = ["Contracts"]) -> Target {
    .target(name: name, dependencies: deps, path: "Sources/Core/\(name)")
}
func service(_ name: String, _ deps: [Target.Dependency] = []) -> Target {
    .target(name: name, dependencies: ["Contracts"] + deps, path: "Sources/Services/\(name)")
}
/// 组件只准依赖契约、所需服务、共享外观和本插件公共部分，不得出现别的组件。services 就是它可以导入的全部服务与共享目标，由 DependencyTests 核对。
func component(_ name: String, path: String, services: [Target.Dependency] = []) -> Target {
    .target(name: name, dependencies: ["Contracts"] + services, path: "Sources/Plugins/\(path)")
}
func tests(_ name: String, _ deps: [Target.Dependency]) -> Target {
    .testTarget(name: name, dependencies: ["Contracts", "ToolkitTestSupport"] + deps, path: "Tests/\(name)")
}

let package = Package(
    name: "Toolkit",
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
            "Look",
            "Hotkeys",
            "ExternalRequests", "RequestReview",
            "Providers",
            "CaptureShot",
            "CaptureEditor",
            "CapturePin",
        ]),
        .executable(name: "stagecheck", targets: ["StageCheckTool"]),
    ],
    targets: [
        core("Contracts", []),
        core("CapabilityAccess"),
        core("CommandRouting", ["Contracts", "CapabilityAccess"]),
        core("PluginRuntime", ["Contracts", "CapabilityAccess"]),
        // 共享外观。只用系统框架，不依赖契约，所以不走上面几个写法。
        .target(name: "Look", path: "Sources/Shared/Look"),
        service("StillCapture"),
        service("Selection", ["StillCapture", "Look"]),
        service("MicrophoneAccess"),
        service("MenuKeys"),
        service("SystemKeys"),
        core("Hotkeys"),
        service("ExternalRequests"),
        // 发送确认框。用到它的只有 App 的登记，组件经 ExternalRequests 弹出。
        .target(name: "RequestReview", dependencies: ["Contracts", "ExternalRequests"], path: "Sources/Shared/RequestReview"),
        core("WorkBudget"),
        service("ResourcePressure"),
        service("Providers", ["ExternalRequests"]),
        component("CaptureShot", path: "Capture/Shot", services: ["Selection", "Look"]),
        component("CaptureEditor", path: "Capture/Editor", services: ["Look"]),
        component("CapturePin", path: "Capture/Pin", services: ["Look"]),
        // 测试替身。不列入 products，App 链接不到。
        .target(name: "ToolkitTestSupport", dependencies: [
            "Contracts", "CapabilityAccess", "CommandRouting", "PluginRuntime",
            "StillCapture", "Selection",
            "MicrophoneAccess",
            "Hotkeys",
            "ExternalRequests",
            "WorkBudget",
            "Providers",
        ], path: "Sources/TestSupport"),
        tests("ContractsTests", ["StageCheck"]),
        tests("CommandRoutingTests", ["CapabilityAccess", "CommandRouting"]),
        tests("PluginRuntimeTests", ["PluginRuntime"]),
        tests("LookTests", ["Look"]),
        tests("StillCaptureTests", ["StillCapture"]),
        tests("SelectionTests", ["StillCapture", "Selection"]),
        tests("MicrophoneAccessTests", ["MicrophoneAccess"]),
        tests("MenuKeysTests", ["MenuKeys"]),
        tests("SystemKeysTests", ["SystemKeys", "Hotkeys"]),
        tests("HotkeysTests", ["Hotkeys", "HotkeyHolder"]),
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
        tests("EditorOffscreenTests", ["CaptureEditor", "Look"]),
        tests("CapturePinTests", ["CapturePin"]),
        // 分阶段检查（T07）：统计与报告、在应用之外采样的命令行工具、它们的测试。应用链接不到。
        .target(name: "StageCheck", dependencies: ["Contracts"], path: "Tests/StageCheck"),
        .executableTarget(name: "StageCheckTool", dependencies: ["StageCheck"], path: "Tests/StageCheckTool"),
        tests("ReleaseMatrix", ["StageCheck", "PluginRuntime", "Hotkeys"]),
        // 三个真实组件放在一起只有这一处。去掉任一组件时连同这一行删掉。
        tests("CaptureFlowTests", ["CaptureShot", "CaptureEditor", "CapturePin", "Hotkeys"]),
    ],
    swiftLanguageModes: [.v6]
)
