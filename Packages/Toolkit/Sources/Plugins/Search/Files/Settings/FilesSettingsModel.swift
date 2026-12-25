import Contracts
import Observation
import SearchCommon

/// 文件组件的两块设置共用的读写。组件关着时照样能改。
@MainActor @Observable final class FilesSettingsModel {
    private(set) var settings = FilesSettings()
    @ObservationIgnored private let context: SettingsContext
    @ObservationIgnored private var watching: Subscription?
    @ObservationIgnored private var work: Task<Void, Never>?
    init(context: SettingsContext) { self.context = context; settings = .load(context.preferences) }

    /// 页面看得见时才订阅：面板上的「正文」、另一块设置改的都要跟上。
    func start() {
        settings = .load(context.preferences)
        watching = context.changes.observe { [weak self] in
            guard let self else { return }
            let latest = FilesSettings.load(context.preferences)
            if latest != settings { settings = latest }
        }
    }
    func stop() { watching = nil }

    var searchesContent: Bool {
        get { settings.searchesContent }
        set { change { $0.searchesContent = newValue } }
    }
    var excludes: [ExcludeRule] {
        get { settings.excludes }
        set { change { $0.excludes = newValue } }
    }
    var putsFrequentFirst: Bool { get { settings.opens.isOn } set { change(onlyOpens: true) { $0.opens.isOn = newValue } } }
    func clearOpens() { change(onlyOpens: true) { $0.opens.clear() } }
    /// - Parameter onlyOpens: 只动了打开次数，不叫索引对账。
    private func change(onlyOpens: Bool = false, _ edit: (inout FilesSettings) -> Void) {
        do throws(ActionError) { settings = try FilesSettings.edit(context.preferences, edit) } catch {
            work = Task { [context] in _ = await context.prompts.ask(Question(title: "没有保存", buttons: [.init(id: "close", title: "关闭", role: .cancel)])) }
            return
        }
        // 没有实例时不为改一条规则去建：下次用到会照新的来。有目录却没有实例只会是组件关着。
        let live = context.liveInstance() as? FilesComponent
        if onlyOpens { live?.reloadOpens() } else { live?.reload() }
    }
}
