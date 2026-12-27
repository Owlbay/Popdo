import AppWords
import Contracts

extension Registration {
    /// 设置里的「正在运行」页。
    static let hostRunning = Registration(pages: { app in
        let page = name("正在运行")
        return [SidebarEntry("running", page.text, symbol: "waveform.path.ecg", section: .general, searchNames: SearchNames(page)) {
            RunningPage(model: RunningModel(center: app.center, runtime: app.runtime, ledger: app.ledger, features: app.pluginCenter))
        }]
    })
}
