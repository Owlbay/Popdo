import Contracts
import Hotkeys
import KeyDirectory

extension Registration {
    /// 快捷键目录，全应用一份。公共部分，不随「查快捷键」开关：快捷键页也用它。
    static let keyDirectory = Registration(services: { app in
        let host = keyDirectoryHost(app), directory = KeyDirectoryCenter(own: host.own, recheck: host.recheck)
        app.capabilities.register(.keyDirectory) { _ in directory }
        app.shortcuts.directory = directory
    })
    /// 目录要宿主给的两样。单独一处，测试换掉系统的读取口时用的还是正式的接线。
    static func keyDirectoryHost(_ app: Composition) -> (own: @MainActor () -> OwnKeys, recheck: @MainActor () -> Void) {
        // 能力表留着目录，目录再留住装配处就放不掉了。
        ({ [weak app] in app.map(OwnKeys.init) ?? OwnKeys() }, { [weak app] in app?.hotkeys.recheck() })
    }
}

extension OwnKeys {
    /// 只转述快捷键中心与动作目录：谁占着谁、是不是撞上固定按键，由快捷键目录判断。
    /// 次序与固定按键都取快捷键页的那一份。动作已经不在的绑定没有名称可写，不列，由那一页提示清理。
    @MainActor init(_ app: Composition) {
        let catalog = app.center.catalog, hotkeys = app.hotkeys
        self.init(global: app.shortcuts.order.compactMap { id in
            guard let action = catalog.action(id), let binding = hotkeys.bindings[id], let state = OwnKey.State(hotkeys.state(of: id), in: catalog) else { return nil }
            return OwnKey(id: id, title: action.title, aliases: action.aliases, symbol: action.symbol, combo: binding.combo, state: state)
        }, fixed: app.shortcuts.fixed.flatMap { group in
            group.rows.map { FixedKey(id: $0.id, title: $0.title, scope: group.id, place: group.title, combos: $0.combos) }
        })
    }
}
extension OwnKey.State {
    /// 没有设置的返回 nil。
    init?(_ state: BindingState, in catalog: Catalog) {
        func feature(_ component: ComponentManifest) -> OwnKey.Feature { .init(id: component.id, title: component.title) }
        switch state {
        case .unbound: return nil
        case .active, .suspended(nil): self = .active   // 原因为空即正在录入或 `pauseAll()` 期间，只是暂时撤下
        case .conflicted(.occupied): self = .occupied
        case .conflicted(.reserved): self = .reserved
        case .conflicted(.system): self = .refusedBySystem
        case .suspended(.disabled(let id)): self = .featureOff(catalog.component(id).map(feature) ?? .init(id: id, title: id.rawValue))
        case .suspended(.missing(let capability)): self = .needs(catalog.components.filter { $0.provides.contains(capability) }.map(feature))
        case .suspended, .paused: self = .idle
        }
    }
}
