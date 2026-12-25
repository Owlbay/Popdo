import Contracts

extension Registration {
    /// 询问、结果提示、文件面板与文件操作。提示与文件各一份，按组件记账。
    static let hostDialogs = Registration(services: { app in
        let notices = SystemNotices(focus: app.focus), files = SystemFiles(desk: SystemFileDesk(focus: app.focus)), work = SystemFileWork(desk: SystemWorkDesk(focus: app.focus))
        app.capabilities.register(.prompts) { [dialogs = app.dialogs] in SystemPrompts(owner: $0, show: dialogs.show) }
        app.capabilities.register(.unsaved) { [unowned runtime = app.runtime] owner in
            UnsavedGate { () async throws(ActionError) in
                let name = runtime.catalog.component(owner.component)?.title ?? ""
                let failure = await PluginCenterDialogs.$occasion.withValue(.closing(name)) { () async -> ActionError? in
                    do throws(ActionError) { try await runtime.settleUnsaved(of: owner.component); return nil } catch { return error }
                }
                if let failure { throw failure }
            }
        }
        app.capabilities.register(.notices) { notices.service(for: $0) }
        app.capabilities.register(.files) { files.service(for: $0) }
        app.capabilities.register(.fileWork) { work.service(for: $0) }
    })
}
