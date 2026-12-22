import Contracts

/// 一个登记单元。每张功能卡写一个自己的文件，只声明这个值。
@MainActor struct Registration {
    /// 所属插件；只提供服务的登记为 nil。
    var plugin: PluginID?
    var components: [any Component.Type] = []
    /// 往能力表登记服务。
    var services: (Composition) -> Void = { _ in }
}
