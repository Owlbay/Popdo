import CommandHold
import Contracts

extension Registration {
    /// 全应用唯一留意长按 ⌘ 的一处。只登记服务；没有组件订阅，就不装监听。
    static let commandHold = Registration(services: { app in
        // 有没有权限问宿主，变化也用宿主那一份信号；信号在有人订阅时才取，不依赖登记的先后。
        let center = CommandHoldCenter(events: app.systemEvents, isTrusted: { [permissions = app.permissions] in permissions.isGranted(.accessibility) }, trustChanges: { [weak app] in
            app.flatMap { $0.capabilities.service(.permissionCenter, for: $0.ledger.host)?.changes }
        })
        app.capabilities.register(.commandHold) { _ in center }
    })
}
