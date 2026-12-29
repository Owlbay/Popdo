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
    /// 开启前确认；返回假则这个组件不开。首次打开窗会先拿一份存不进设置的上下文来问，点「开始」再照答复走一遍：
    /// 所以先存同意，存成了才做别的（如读一次剪贴板）；存不进去就停下。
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
        /// 所属组件行下方、动作行之前的几行。
        case below
        /// 所属组件的动作行之后的几行，与动作在同一张卡里（画板 MicSettings 的「按键方式」）。
        case afterActions
        /// 组件行的行尾。
        case trailing
        /// 组件卡之后的一块，按次序排。
        case page(order: Int)
    }
    var component: ComponentID
    var slot: Slot
    /// 自己摆键帽的动作：这一块显示着的时候，功能页不再另给它们各列一行。只认同一个功能的。
    /// 查找与 `.reveal(.shortcut)` 会停到这一块，并把动作编号当锚点送来（`revealAnchor`）；键帽那一处写 `.id(编号)` 就能滚到。
    var actions: [ActionID] = []
    var view: @MainActor (SettingsContext) -> AnyView
    /// 这一块能在设置的查找里单独找到时给它；`mark` 与视图上 `searchMark(_:)` 用的是同一个值。
    var find: SidebarEntry.Component? = nil
}
