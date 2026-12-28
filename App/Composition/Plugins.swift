import AppWords
import Contracts

/// 统一注册表。每个名字一个登记文件，各组以后只改自己的那个文件。同插件的组件按这里的次序列出。
/// 应用目标里不能有两个同名文件，所以 OCR、语音的外接登记，文件名带上插件名。
extension Composition {
#if STAGE_EMPTY_HOST   // 检查用的空宿主构建，见 Config/EmptyHost.xcconfig
    static let registrations: [Registration] = []
#else
    static let registrations: [Registration] = [
        .hostAppearance, .hostData, .hostSettings, .hostDialogs, .hostPermissions, .hostShortcuts, .hostServices, .hostRunning, .hostIntake,
        .selection,
        .microphone,
        .external,
        .providers,
        .workload,
        .liveCapture,
        .scrollEvents,
        .commandHold,
        .keyDirectory,
        .searchApps, .searchFiles, .searchIndex,
        .shot,
        .editor,
        .pin,
        .shelf,
        .scroll,
        .phrasesList,
        .clipboardHistory,
        .ocrVision, .ocrQuickCopy, .ocrFormula, .ocrExternal,
        .translatePanel, .translateSystem, .translateModel, .translateAPI, .translateVendors,
        .speechDictation, .speechInsert, .speechExternal,
        .recordCommon, .recordVideo, .recordGIF,
        .windowsLayout,
        .mouseScroll,
        .shortcutsMap,
    ]
#endif
    /// 插件本身的名称、图标与顺序；组件由上面的登记归入。
    static let pluginHeaders: [PluginManifest] = [
        PluginManifest(id: "search", title: name("搜索"), symbol: "magnifyingglass", order: 5, components: []),
        PluginManifest(id: "capture", title: name("截图"), symbol: "dot.viewfinder", order: 10, components: []),
        PluginManifest(id: "phrases", title: name("常用短语"), symbol: "text.quote", order: 15, components: []),
        PluginManifest(id: "clipboard", title: name("剪贴板"), symbol: "clipboard", order: 20, components: []),
        PluginManifest(id: "ocr", title: name("OCR"), symbol: "text.viewfinder", order: 40, components: []),
        PluginManifest(id: "translate", title: name("翻译"), symbol: "translate", order: 50, components: []),
        PluginManifest(id: "speech", title: name("语音输入"), symbol: "mic", order: 60, components: []),
        PluginManifest(id: "record", title: name("录制"), symbol: "record.circle", order: 70, components: []),
        PluginManifest(id: "windows", title: name("窗口"), symbol: "rectangle.split.2x1", order: 80, components: []),
        PluginManifest(id: "mouse", title: name("鼠标"), symbol: "computermouse", order: 85, components: []),
        PluginManifest(id: "shortcuts", title: name("查快捷键"), symbol: "command", order: 90, components: []),
    ]
    static var plugins: [PluginManifest] { plugins(from: pluginHeaders, registrations) }

    /// 没有组件的插件不列出：未交付的功能不该出现在界面上。只有公共部分的也不列：它没有自己的开关，单独开不了。
    static func plugins(from headers: [PluginManifest], _ registrations: [Registration]) -> [PluginManifest] {
        headers.map { header in
            var plugin = header
            plugin.components = registrations.filter { $0.plugin == header.id }.flatMap(\.components).map { $0.manifest }
            return plugin
        }.filter { $0.components.contains { !$0.isShared } }
    }
}
