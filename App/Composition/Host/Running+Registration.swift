import Contracts

extension Registration {
    /// 设置里的「正在运行」页。
    static let hostRunning = Registration(pages: { app in
        [SidebarEntry("running", "正在运行", symbol: "waveform.path.ecg", section: .general) {
            RunningPage(model: RunningModel(center: app.center, runtime: app.runtime, ledger: app.ledger, features: app.pluginCenter))
        }]
    })
}
