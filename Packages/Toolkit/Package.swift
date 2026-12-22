// swift-tools-version: 6.2
import PackageDescription

// 目录即目标：新增一张卡 = 新目录 + targets 一行 + library 里一个名字。
func core(_ name: String, _ deps: [Target.Dependency] = ["Contracts"]) -> Target {
    .target(name: name, dependencies: deps, path: "Sources/Core/\(name)")
}
func service(_ name: String, _ deps: [Target.Dependency] = []) -> Target {
    .target(name: name, dependencies: ["Contracts"] + deps, path: "Sources/Services/\(name)")
}
/// 组件只准依赖契约、所需服务和本插件公共部分，不得出现别的组件。services 就是它可以导入的全部服务，由 DependencyTests 核对。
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
            "CaptureShot",
            "CaptureEditor",
            "CapturePin",
        ]),
    ],
    targets: [
        core("Contracts", []),
        core("CapabilityAccess"),
        core("CommandRouting", ["Contracts", "CapabilityAccess"]),
        core("PluginRuntime", ["Contracts", "CapabilityAccess"]),
        service("StillCapture"),
        service("Selection", ["StillCapture"]),
        component("CaptureShot", path: "Capture/Shot", services: ["Selection"]),
        component("CaptureEditor", path: "Capture/Editor"),
        component("CapturePin", path: "Capture/Pin"),
        // 测试替身。不列入 products，App 链接不到。
        .target(name: "ToolkitTestSupport", dependencies: [
            "Contracts", "CapabilityAccess", "CommandRouting", "PluginRuntime",
            "StillCapture", "Selection",
        ], path: "Sources/TestSupport"),
        tests("ContractsTests", []),
        tests("CommandRoutingTests", ["CapabilityAccess", "CommandRouting"]),
        tests("PluginRuntimeTests", ["PluginRuntime"]),
        tests("StillCaptureTests", ["StillCapture"]),
        tests("SelectionTests", ["StillCapture", "Selection"]),
        tests("CaptureShotTests", ["CaptureShot", "StillCapture", "Selection"]),
        tests("CaptureEditorTests", ["CaptureEditor"]),
        tests("CapturePinTests", ["CapturePin"]),
    ],
    swiftLanguageModes: [.v6]
)
