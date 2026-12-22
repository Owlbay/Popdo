import Contracts
import Hotkeys

extension Bench {
    /// 接上真实的快捷键中心。与正式装配一样，在全部能力登记完之后调用。
    public func startHotkeys(_ registrar: FakeRegistrar, bindings: [ActionID: HotkeyBinding] = [:]) -> HotkeyCenter {
        let hotkeys = HotkeyCenter(center: router, registrar: registrar, bindings: bindings, events: events)
        hotkeys.start()
        return hotkeys
    }
}
