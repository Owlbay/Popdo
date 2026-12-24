import Observation

/// 视图读它，动作从它发出去。规则都在组件里，这里不做判断。
@MainActor @Observable final class PanelModel {
    var state = PanelState()
    @ObservationIgnored var send: (PanelCommand) -> Void = { _ in }
}
