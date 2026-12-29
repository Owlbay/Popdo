import Contracts

/// 长按 ⌘ 的开始与结束。
public enum CommandHold: Sendable { case began, ended }

/// 能力 `.commandHold`：全应用唯一留意长按 ⌘ 的地方（快捷键整表规格第 8 节）。只看修饰键，不知道用户按了别的什么键。
@MainActor public protocol CommandHoldSource: AnyObject {
    /// 只在有人订阅、又有「辅助功能」权限时监听；最后一个凭据结束即撤掉。不请求权限，给了就自动开始。
    ///
    /// 对每个订阅者 `began` 与 `ended` 一定成对：显示期间撤销订阅，会在撤销的当场补一个 `ended`；显示期间才来的，等下一次。
    func watch(_ body: @escaping @MainActor (CommandHold) -> Void) -> Subscription
}

extension Capability where Service == any CommandHoldSource {
    public static var commandHold: Self { Self("service.commandHold") }
}
