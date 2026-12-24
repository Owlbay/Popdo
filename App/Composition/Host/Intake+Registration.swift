import Contracts

extension Registration {
    /// 搜索面板的拖入、粘贴与两行键盘入口。面板从 `IntakeSource` 上取到同一个模型。
    static let hostIntake = Registration(searchSources: { app in
        let access = IntakeModel.Access(files: { [unowned app] in app.capabilities.service(.files, for: app.ledger.host) },
                                        images: { [unowned app] in app.capabilities.service(.imageFiles, for: app.ledger.host) },
                                        board: { [board = app.pasteboard] in board },
                                        isDenied: { [board = app.pasteboard] in if #available(macOS 15.4, *) { board.accessBehavior == .alwaysDeny } else { false } },
                                        isRecovering: { [features = app.pluginCenter] in features.isRecovering },
                                        enable: { [features = app.pluginCenter, unowned app] id in
                                            await features.setComponent(id, on: true)
                                            // 没有默认项，要用户先勾。
                                            if features.choosing != nil, let plugin = app.center.catalog.plugin(of: id) { app.capabilities.service(.reveal, for: app.ledger.host)?.reveal(.feature(plugin)) }
                                        })
        return [IntakeSource(IntakeModel(center: app.center, owner: app.ledger.host, focus: app.focus, access: access))]
    })
}
