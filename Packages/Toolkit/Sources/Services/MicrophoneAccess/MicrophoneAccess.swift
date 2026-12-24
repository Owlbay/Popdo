import Contracts

/// 正在用麦克风的一方。
public struct MicrophoneUser: Sendable, Equatable {
    public let component: ComponentID
    public let session: InvocationID
    /// 界面里的叫法，如「录屏」「听写」，别的组件据此写「录屏正在用麦克风」「回到录屏」。
    public let title: String
    public init(component: ComponentID, session: InvocationID, title: String) {
        self.component = component; self.session = session; self.title = title
    }
}

/// 一个可选的麦克风。`id` 可直接交给 `AVCaptureDevice(uniqueID:)` 与 `SCStreamConfiguration.microphoneCaptureDeviceID`。
public struct MicrophoneDevice: Sendable, Identifiable, Equatable {
    public let id: String
    public let name: String
    public init(id: String, name: String) { self.id = id; self.name = name }
}

/// 能力 `.microphone`：全应用同时只有一方用麦克风（VID-03、SES-02）。
/// 只管谁在用，不采音、不查也不要授权，采音由使用者自己做。授权分两种：
/// 每次都收音的动作（听写）声明 `.microphone` 权限，由路由在执行前请求；
/// 麦克风可选的动作（录屏）不声明，否则不开麦克风也会先要授权（VID-02），打开麦克风时再请求，入口由 T12 提供。
@MainActor public protocol MicrophoneService: AnyObject {
    /// 占下麦克风。真正收音之前调用，不收音的录屏不调用。
    ///
    /// 占用持续到返回的 `Hold` 释放：暂停期间继续拿着；停止、出错、锁屏、休眠与 `shutdown()` 时
    /// 先停止收音，再立即 `release()`，不等转写或封装。重复释放、迟到的释放都碰不到后来的使用者。
    /// - Parameter title: 自己在界面里的叫法，见 `MicrophoneUser.title`。
    /// - Throws: 已有人在用时抛 `.busy(占用者, 它的会话)`，不排队也不打断对方，自己的另一个会话也算；此刻 `user` 就是那个占用者。
    ///   自己显示了「录屏正在用麦克风」就改抛 `.cancelled`，否则宿主会再弹一个失败窗并抢走前台；没有自己的界面才原样抛出。
    func acquire(as title: String, for session: InvocationID) throws(ActionError) -> Hold
    /// 现在谁在用，没人用时为 nil。
    var user: MicrophoneUser? { get }
    /// 「回到录屏」：把占用者的界面带回来。它已经用完时什么也不做，不会错认后来的使用者。
    func reveal(_ user: MicrophoneUser)
    /// 现在能选的麦克风，每次现查，列出设备不需要授权。不含「跟随系统」，那一项由界面自己加。
    var devices: [MicrophoneDevice] { get }
}

extension Capability where Service == any MicrophoneService {
    public static var microphone: Self { Self("service.microphone") }
}
