import AppKit
import Contracts
import Words

/// 屏幕上的全部东西：取景层、准备条、倒计时、黄框、贴着目标的控制条。每个席位一份。
/// 测试给一个只记调用的替身，服务的状态机因此不开窗口就能测。
@MainActor protocol LiveSurface: AnyObject {
    func open(_ framing: Framing)
    /// 询问与授权的窗口要露出来：取景层盖着整块屏，不先让开就看不见它们。
    func setAside(_ isAside: Bool)
    func closeFraming()
    /// 黄框。目标挪了地方也由它跟过去，控制条一起走。
    func outline(_ style: LiveFrameStyle, at place: LivePlace, isWindow: Bool)
    func attach(_ view: NSView, at anchor: LiveAnchor)
    /// 准备时是取景层，要拿回键盘；录制中是控制条，不碰键盘。
    func reveal()
    /// 「继续」返回 true。取景层收起、Task 取消都算否。
    func confirm(_ size: String) async -> Bool
    /// 全部收起。可重复调用。
    func close()
}

/// 全应用唯一的实时席位，从准备到收完尾都是它。放手的次序固定：麦克风、席位、窗口。
@MainActor final class LiveSeat {
    let owner: Owner, session: InvocationID, surface: any LiveSurface
    /// 只有打开了麦克风才有；暂停期间继续拿着。
    var microphone: Hold?
    /// 正占着的准备或会话。使用者没留住它也不能提前消失，否则没有人来收尾。
    var holder: AnyObject?
    private(set) var isFree = false
    private let hold: Hold, onFree: () -> Void
    init(owner: Owner, session: InvocationID, surface: any LiveSurface, onFree: @escaping () -> Void) {
        self.owner = owner; self.session = session; self.surface = surface; self.onFree = onFree
        hold = owner.ledger.hold(label: tr("实时采集"), for: owner)
    }
    func releaseMicrophone() { microphone?.release(); microphone = nil }
    func free() {
        guard !isFree else { return }
        isFree = true
        releaseMicrophone()
        hold.release()
        onFree()
        surface.close()
        holder = nil
    }
}
