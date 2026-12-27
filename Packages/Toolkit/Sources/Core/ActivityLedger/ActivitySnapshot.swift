import Contracts
import Words

/// 把几处来源并成「正在运行」页的行。纯函数：不创建实例、不订阅、不计时，每次收到变化就整个重算。
public enum ActivitySnapshot {
    /// 组的次序同 `ActivityRow.Group`。「进行中」里依次是没停干净、正在停止、会话（按开始先后）、后台作业；其余按目录次序。
    /// - Parameters:
    ///   - unreleased: 正在停止或没停干净的组件。它的实例还在，会照旧报告会话与内容，但什么都点不了，所以只留这一行。
    ///   - finishTitles: 不叫「停止」的结束动词，如长截图的「完成」。
    ///   - deferralText: 系统暂缓的短句，各页共用宿主那一份。
    public static func rows(sessions: [Session] = [], unreleased: [ComponentID: Unreleased] = [:],
                            activities: [(component: ComponentID, activity: Activity)] = [], holdings: [Holding] = [],
                            unsaved: [(component: ComponentID, item: UnsavedItem)] = [], catalog: Catalog,
                            finishTitles: [ActionID: String] = [:], deferralText: (DeferralReason) -> String) -> [ActivityRow] {
        let stuck = catalog.components.compactMap { component in unreleased[component.id].map { row(for: component, $0, in: catalog) } }
        let running = sessions.filter { !$0.action.controls.isEmpty && unreleased[$0.component] == nil }
            .map { row(for: $0, finish: finishTitles[$0.action.id] ?? tr("停止")) }
        let live = activities.filter { unreleased[$0.component] == nil }
        let works = live.map { row(for: $0.activity, of: $0.component, in: catalog, deferralText) }
        // 菜单靠保持项显示「正在记录」，这里已经有它的监听那一行，不列第二遍。
        let controls = Set(live.compactMap { $0.activity.control })
        let kept = holdings.compactMap { holding -> ActivityRow? in
            guard let owner = catalog.owner(of: holding.action), unreleased[owner] == nil, !controls.contains(holding.action) else { return nil }
            return ActivityRow(.holding(holding.action), .kept, owner: owner, title: holding.title, symbol: holding.symbol,
                               detail: holding.detail ?? (holding.count > 0 ? "\(holding.count)" : nil),
                               buttons: ([holding.action] + holding.more).compactMap { button(for: $0, in: catalog) })
        }
        // 已经有汇总行的组件不再逐条列，否则「3 张贴图」下面又是三行贴图。
        let summed = Set(kept.map(\.owner))
        let drafts = unsaved.filter { unreleased[$0.component] == nil && !summed.contains($0.component) }.map { id, item in
            ActivityRow(.unsaved(item.id), .kept, owner: id, title: item.title, symbol: catalog.symbol(of: id), detail: tr(key: .init("state.unsaved", defaultValue: "没有保存", comment: "「正在运行」页里还没保存的东西")),
                        buttons: [.init(tr("打开"), .open(id, item.id))])
        }
        return stuck.filter { $0.mark == .warning } + stuck.filter { $0.mark != .warning } + running
            + works.filter { $0.group == .running } + works.filter { $0.group == .standing } + kept + drafts
    }

    /// 占着麦克风、采集、后台工作这类资源的组件。一份资源几方共用时每一方都算，清理没成功的算在最后一方名下。
    /// 图像在账本上带着大小，只占内存，不算：钉着一张贴图不是在运行。
    public static func occupants(in entries: [Ledger.Entry]) -> Set<ComponentID> {
        Set(entries.filter { $0.bytes == 0 }.flatMap(\.holders).map(\.component))
    }

    private static func row(for component: ComponentManifest, _ state: Unreleased, in catalog: Catalog) -> ActivityRow {
        var row = ActivityRow(.release(component.id), .running, owner: component.id, title: component.title, symbol: catalog.symbol(of: component.id),
                              detail: tr("正在停止"), mark: .spinner)
        if case .failed(let reason) = state {
            row.detail = reason; row.mark = .warning
            row.buttons = [.init(tr("重试"), .retryRelease(component.id))]
        }
        return row
    }
    private static func row(for session: Session, finish: String) -> ActivityRow {
        let id = session.id, controls = session.action.controls
        var row = ActivityRow(.session(id), .running, owner: session.component, title: session.action.title, symbol: session.action.symbol)
        let cancel = ActivityRow.Labeled(tr("取消"), .cancel(id))
        // 没有报告过就是还在预览或等授权：没有在录，也没有可以「停止并保留」的内容。
        guard let status = session.status else { row.detail = tr("尚未开始"); row.buttons = [cancel]; return row }
        guard !session.isWindingUp else { row.detail = tr("正在收尾"); row.mark = .spinner; return row }
        let words = [status.text, status.paused ? tr("已暂停") : ""].filter { !$0.isEmpty }
        row.detail = words.count == 2 ? tr("\(words[0])，\(words[1])") : words.first
        row.clock = status.clock
        row.mark = status.paused ? .none : session.action.effects.contains(.startsLiveCapture) ? .recording : .spinner
        if controls.contains(.finish) {
            row.buttons = [.init(finish, symbol: "stop.fill", .control(.finish, id))]
        } else if status.paused, controls.contains(.resume) {
            row.buttons = [.init(tr("继续"), symbol: "play.fill", .control(.resume, id)), cancel]
        } else if !status.paused, controls.contains(.pause) {
            row.buttons = [.init(tr("暂停"), symbol: "pause.fill", .control(.pause, id)), cancel]
        } else {
            row.buttons = [cancel]
        }
        return row
    }
    private static func row(for activity: Activity, of id: ComponentID, in catalog: Catalog, _ deferralText: (DeferralReason) -> String) -> ActivityRow {
        var row = ActivityRow(.activity(id, activity.id), .running, owner: id, title: activity.title, symbol: activity.symbol, detail: activity.detail)
        var own = activity.control.flatMap { button(for: $0, in: catalog) }
        let named = activity.control.flatMap(catalog.action)?.entryTitles[.settings] != nil
        // 监听的控制只有暂停、继续，或把它关掉的开关；这里已经写着是什么事，按钮只留动词，不重复动作的全名。
        func shorten(_ title: String, _ symbol: String) { if !named { own?.title = title; own?.symbol = symbol } }
        switch activity.state {
        case .running: row.mark = .spinner
        case .deferred(let reason): row.detail = deferralText(reason)
        case .attention(let reason): row.detail = reason; row.mark = .warning
        case .listening:
            row.group = .standing
            if activity.control.flatMap(catalog.action)?.isToggle == true { shorten(tr(key: .init("feature.off", defaultValue: "关闭", comment: "关掉一项功能")), "") } else { shorten(tr("暂停"), "pause.fill") }
        case .paused:
            row.group = .standing; row.detail = tr("已暂停")
            shorten(tr("继续"), "play.fill")
        }
        row.buttons = own.map { [$0] } ?? []
        // 公共部分没有自己的开关，关不了。
        if row.buttons.isEmpty, row.group == .standing, catalog.component(id)?.isShared == false { row.buttons = [.init(tr(key: .init("feature.off", defaultValue: "关闭", comment: "关掉一项功能")), .closeComponent(id))] }
        return row
    }
    /// 动作不在目录里（被隔离），或既不能从设置也不能从菜单发起，就不给按钮。
    private static func button(for id: ActionID, in catalog: Catalog) -> ActivityRow.Labeled? {
        guard let action = catalog.action(id), let entry = [EntryID.settings, .menu].first(where: action.entries.contains) else { return nil }
        return .init(action.entryTitles[.settings] ?? action.title, .action(id, from: entry))
    }
}

extension Catalog {
    /// 组件没写图标时用功能的。
    func symbol(of id: ComponentID) -> String {
        if let symbol = component(id)?.symbol, !symbol.isEmpty { return symbol }
        return plugin(of: id).flatMap(plugin)?.symbol ?? ""
    }
}
