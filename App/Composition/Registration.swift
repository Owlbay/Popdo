import Contracts
import SwiftUI

/// 一个登记单元。每张功能卡写一个自己的文件，只声明这个值。
@MainActor struct Registration {
    /// 所属插件；只提供服务的登记为 nil。
    var plugin: PluginID?
    var components: [any Component.Type] = []
    /// 往能力表登记服务。
    var services: (Composition) -> Void = { _ in }
    /// 功能页上属于组件的设置区。
    var settings: [SettingsSection] = []
    /// 开启前确认；返回假则这个组件不开。
    var beforeEnable: [ComponentID: @MainActor (SettingsContext) async -> Bool] = [:]
    /// 组件关着时的维护，如清理到期内容。必须响应取消。
    var maintenance: [ComponentID: @MainActor (SettingsContext) async -> Void] = [:]
    /// 启动完成时接一次线，如系统服务菜单的处理者。此时外壳已经能打开设置与搜索。
    var launch: @MainActor (Composition) -> Void = { _ in }
    /// 宿主各卡的设置页，在侧栏里的位置由 `Composition.generalPages` 按编号定。会反复调用，只读状态，不做别的。
    var pages: @MainActor (Composition) -> [SidebarEntry] = { _ in [] }
    /// 宿主的搜索来源，排在命令之后。只在造搜索面板时调用一次。
    var searchSources: @MainActor (Composition) -> [any SearchSource] = { _ in [] }
}

/// 功能页上的一块设置，由组件自己的目标给出视图。组件关着时照常显示，所以只给它设置上下文，不给实例。
struct SettingsSection {
    enum Slot {
        /// 所属组件行下方的几行。
        case below
        /// 组件行的行尾。
        case trailing
        /// 组件卡之后的一块，按次序排。
        case page(order: Int)
    }
    var component: ComponentID
    var slot: Slot
    var view: @MainActor (SettingsContext) -> AnyView
}
