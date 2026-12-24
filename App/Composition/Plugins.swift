import Contracts

/// 统一注册表。这是多张卡都要改的唯一一处装配代码：每卡加一行，由主会话串行集成。
extension Composition {
#if STAGE_EMPTY_HOST   // 检查用的空宿主构建，见 Config/EmptyHost.xcconfig
    static let registrations: [Registration] = []
#else
    static let registrations: [Registration] = [
        .selection,
        .microphone,
        .external,
        .workload,
        .shot,
        .editor,
        .pin,
    ]
#endif
    /// 插件本身的名称、图标与顺序；组件由上面的登记归入。
    static let pluginHeaders: [PluginManifest] = [
        PluginManifest(id: "capture", title: "截图", symbol: "dot.viewfinder", order: 10, components: []),
    ]
    static var plugins: [PluginManifest] { plugins(from: pluginHeaders, registrations) }

    /// 没有组件的插件不列出：未交付的功能不该出现在界面上。
    static func plugins(from headers: [PluginManifest], _ registrations: [Registration]) -> [PluginManifest] {
        headers.map { header in
            var plugin = header
            plugin.components = registrations.filter { $0.plugin == header.id }.flatMap(\.components).map { $0.manifest }
            return plugin
        }.filter { !$0.components.isEmpty }
    }
}
