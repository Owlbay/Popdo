import AppKit
import Contracts
import CoreMedia
import CoreVideo
import Words

/// 能力 `.liveCapture`。登记时按 Owner 各发一份门面；全应用同时只有一个实时席位，准备、录制与暂停期间都占着（SES-01）。
/// 不登记 `status`：可用性判断在 `onRepeat` 之前，报了占用，再按一次同一个键就回不到已有的控制条。
///
/// 只交帧与声音，不编码、不写盘。「给后台让路」（LIT-02）由使用者自己登记：拿到会话后 `workload.begin(_, .recording)`，
/// 写完再 `finish()`，因为要让到写完为止，只有使用者知道什么时候写完。
@MainActor public protocol LiveCaptureService: AnyObject {
    /// 取得席位并显示取景层与准备条。返回时取景层已在屏上。
    /// 席位被占抛 `.busy(占用组件, 它的会话)`，`plan.target` 已不在抛 `.stale`，没有录屏权限抛 `.needsPermission`。抛错时屏幕上不留任何窗口。
    func prepare(_ plan: LivePlan, for call: Invocation) async throws(ActionError) -> any LivePreparation
    /// 用户上次选的倒计时，各使用者共用一份，存在 `service.liveCapture`。设置页的「倒计时」一行读写它。
    var countdown: LiveCountdown { get set }
}

@MainActor public protocol LivePreparation: AnyObject, Sendable {
    /// 等用户点「开始」并走完倒计时，或点了使用者放在准备条上的项。只调用一次。
    /// Esc、×、Task 取消抛 `.cancelled`；锁屏、休眠、屏幕增减抛 `.stale`。
    /// 任何一种结束之后取景层与准备条都已收起；只有 `.started` 仍占着席位。
    func outcome() async throws(ActionError) -> LiveOutcome
    /// 取景层与准备条（或倒计时）正在屏上。已经结束、或让开给授权与询问的窗时为假。
    var canReveal: Bool { get }
    /// 把它们带回最前并拿回键盘，不激活本应用。`canReveal` 为假时什么也不做。
    func reveal()
}
public enum LiveOutcome: Sendable {
    case started(any LiveSession)
    /// 点了 `LivePlan.items` 里的一项，席位已放。带上当时选定的位置，供交接。
    case left(item: String, target: ScreenTarget?)
}

/// 一次实时采集。不管怎么结束，都只收尾一次；结束之后除 `stop()`、`ended()` 外的方法不再起作用，旧会话碰不到新会话（CTL-05）。
@MainActor public protocol LiveSession: AnyObject, Sendable {
    var target: ScreenTarget { get }
    /// 输出的像素宽高、每点像素数与帧率，整个会话不变。
    var geometry: LiveGeometry { get }
    /// 实际生效的音源。某一路起不来而用户选了「不录」，`start` 或 `resume` 返回时它就少一路。
    var audio: LiveAudio { get }
    var state: LiveState { get }
    /// 已录时长，扣掉了暂停。可以直接放进 `SessionStatus.clock`。
    var clock: SessionClock { get }
    /// `state` 变化时发；不随帧发。
    var changes: ChangeSignal { get }
    /// 以 `.failed` 结束的是哪一种毛病。那句说明只给人看，要判断就看这里。
    var fault: LiveFault? { get }
    /// 建流并开始送帧，首个完整帧送到 `sink` 之后返回。只能调用一次。抛错即会话已经结束，席位与窗口都已放掉。
    func start(delivering sink: any LiveSink) async throws(ActionError)
    /// 立即停采集与收音：调用之后不会再有一帧送到 `sink`。席位与麦克风占用保留。
    func pause() async
    /// 核对取景没变后重新建流，首帧送到后返回；已经在继续时直接返回，不另开一段。
    /// 取景变了抛 `.stale`，`state` 为 `.paused(.framingChanged)`，改走 `reconfirm()`；继续到一半又 `pause()` 抛 `.cancelled`，仍是暂停；
    /// 其余抛错时看 `state`：目标不在、流起不来都已经结束。
    func resume() async throws(ActionError)
    /// 取景变化之后：像素尺寸已回到开始时的，就把实际范围画出来请用户确认，点了「继续」则恢复采集并返回 true。
    /// 尺寸对不上、用户点「停止」、会话已结束都返回 false，调用方应 `stop()`。返回之前不要再叫一次。
    /// 确认期间框临时画成实线，之后恢复 `setFrame` 设的样子。
    func reconfirm() async -> Bool
    /// 把控制条贴在目标外侧，再调用即换掉前一个。面板归服务：不激活本应用。`view` 靠约束或自身尺寸撑出大小，自带底板时不再垫一层。
    func attach(_ view: NSView, at anchor: LiveAnchor)
    func setFrame(_ style: LiveFrameStyle)
    /// 让控制条闪一下并回到最前（KEY-04）。
    func reveal()
    /// 停流、放麦克风、放席位、收起黄框与控制条。可重复调用，返回同一个结果。
    @discardableResult func stop() async -> LiveEnding
    /// 等到会话结束并收完尾，主动或被动都算。Task 取消不会提前返回。
    func ended() async -> LiveEnding
}

extension LiveSession { public var fault: LiveFault? { nil } }

/// 收帧的一方。依次调用，不会同时进来两次；每段的首帧在主线程上，其余在采集队列上。不得阻塞，也不得反过来等主线程或会话的方法。
/// 时间都在会话时间轴上：首个完整帧为 0，暂停不占时间，也不会倒退。继续后的首帧可能与暂停前最后一帧同一时刻，写入器要求严格递增的自己错开。
public protocol LiveSink: Sendable {
    func video(_ frame: LiveFrame)
    func audio(_ samples: LiveSamples)
}

// MARK: 要什么

public struct LivePlan: Sendable {
    /// 任务名，如「录屏」「录动图」「长截图」；麦克风被占时别处据此写「录屏正在用麦克风」。
    public var title: String
    public var startTitle: String
    /// 可选的取景方式，按这个次序排。只有一种时不显示切换。
    public var modes: [LiveMode]
    /// 交接带来的位置，先替用户选好。
    public var target: ScreenTarget?
    /// 准备条上给哪几路声音的开关，每次都从关开始。空即无声，也不碰麦克风。
    public var audio: Set<LiveSource>
    /// 有没有倒计时。没有就既不倒数，也不显示下拉。
    public var countsDown: Bool
    public var frame: LiveFrameSpec
    /// 使用者放在准备条上的项，点了即以 `.left(item:)` 结束。
    public var items: [LiveBarItem]
    /// 先说清楚再预览的一句话，如「不含刚才的标注和遮挡」（XFR-03）。
    public var note: String?
    /// 这么大能不能录。返回原因（如「范围太大，缩小后再录」）时写在准备条上，「开始」不可点。选定的范围每次变化都会问，要立即返回。
    public var refusal: @MainActor @Sendable (LiveGeometry) -> String?
    public init(title: String, startTitle: String? = nil, modes: [LiveMode] = LiveMode.allCases, target: ScreenTarget? = nil,
                audio: Set<LiveSource> = [], countsDown: Bool = true, frame: LiveFrameSpec, items: [LiveBarItem] = [], note: String? = nil,
                refusal: @escaping @MainActor @Sendable (LiveGeometry) -> String? = { _ in nil }) {
        self.title = title; self.startTitle = startTitle ?? tr("开始"); self.modes = modes; self.target = target; self.audio = audio
        self.countsDown = countsDown; self.frame = frame; self.items = items; self.note = note; self.refusal = refusal
    }
}
public enum LiveMode: String, Sendable, Codable, CaseIterable { case display, window, region }
public enum LiveSource: Sendable, Hashable { case system, microphone }
public enum LiveCountdown: Int, Sendable, Codable, CaseIterable {
    case off = 0, three = 3, five = 5, ten = 10
    public var title: String { self == .off ? tr("关") : tr("\(rawValue) 秒") }
}
public struct LiveFrameSpec: Sendable, Equatable {
    public enum PixelFormat: Sendable { case video420, bgra }
    public var fps: Int, pixelFormat: PixelFormat, showsCursor: Bool
    /// 长边最多多少像素，超过就等比缩小；nil 即按原像素。
    public var maxLongEdge: Int?
    public init(fps: Int, pixelFormat: PixelFormat = .video420, showsCursor: Bool = true, maxLongEdge: Int? = nil) {
        self.fps = fps; self.pixelFormat = pixelFormat; self.showsCursor = showsCursor; self.maxLongEdge = maxLongEdge
    }
}
public enum LiveBarItem: Sendable {
    public struct Option: Sendable, Equatable {
        public var id: String, title: String
        public init(id: String, title: String) { self.id = id; self.title = title }
    }
    /// 排在最前的分段，如「视频｜动图」。点没选中的那一段才算离开，`item` 是它的 `id`。`label` 给旁白念。
    case segment(label: String, options: [Option], selected: String)
    /// 排在倒计时之后的按钮，如「打开视频…」。
    case button(id: String, title: String, symbol: String)
}

// MARK: 会话里的值

public struct LiveGeometry: Sendable, Equatable {
    /// 输出像素，都是偶数。
    public var width: Int, height: Int
    /// 目标所在屏幕每点多少像素；输出被 `maxLongEdge` 缩小时仍是屏幕的。
    public var scale: CGFloat
    public var fps: Int
    public init(width: Int, height: Int, scale: CGFloat, fps: Int) { self.width = width; self.height = height; self.scale = scale; self.fps = fps }
}
/// nil 即没有录这一路。
public struct LiveAudio: Sendable, Equatable {
    /// 范围名：「全部应用」，或窗口所属应用的名称。
    public var system: String?
    /// 设备名。
    public var microphone: String?
    public init(system: String? = nil, microphone: String? = nil) { self.system = system; self.microphone = microphone }
    public var isSilent: Bool { system == nil && microphone == nil }
}
public enum LiveState: Sendable, Equatable {
    case ready, running
    case paused(LivePause)
    case ended(LiveEnding.Reason)
}
public enum LiveFault: Sendable, Equatable {
    /// 首帧之前窗口大小就变了。
    case framingChanged
    case systemAudio
    /// 流自己断了或起不来，系统没说出更具体的原因。
    case broken
}
public enum LivePause: Sendable, Equatable {
    case byUser
    /// 窗口大小、分辨率或缩放变了，不匹配的那一帧没有送出（VID-01）。
    case framingChanged
}
public struct LiveEnding: Sendable, Equatable {
    public enum Reason: Sendable, Equatable {
        /// 使用者调了 `stop()`，或用户在系统的录屏指示里点了停止。
        case stopped
        case locked, sleeping, displayRemoved, targetClosed, permissionRevoked, microphoneLost, ownerDeactivated
        /// 说明面向用户。
        case failed(String)
    }
    public var reason: Reason
    /// 扣掉暂停之后录了多久；一帧都没有时为零。
    public var elapsed: Duration
    public init(_ reason: Reason, elapsed: Duration) { self.reason = reason; self.elapsed = elapsed }
}
/// 像素缓冲归系统的缓冲池，尽快用完放手，攥着几张不放采集就会停。只读，所以可以跨线程交出去。
public struct LiveFrame: @unchecked Sendable {
    public enum Status: Sendable {
        case complete
        /// 画面和上一帧一样，系统不给像素。
        case idle
    }
    /// `.idle` 时为 nil。
    public var buffer: CVPixelBuffer?
    public var time: CMTime
    public var status: Status
    /// 内容在缓冲里的位置，单位是点。
    public var contentRect: CGRect
    public init(buffer: CVPixelBuffer?, time: CMTime, status: Status = .complete, contentRect: CGRect = .zero) {
        self.buffer = buffer; self.time = time; self.status = status; self.contentRect = contentRect
    }
}
/// `time` 与 `buffer` 自己的时间戳不同，写入时以 `time` 为准。只读，所以可以跨线程交出去。
public struct LiveSamples: @unchecked Sendable {
    public var buffer: CMSampleBuffer
    public var time: CMTime
    public var source: LiveSource
    public init(buffer: CMSampleBuffer, time: CMTime, source: LiveSource) { self.buffer = buffer; self.time = time; self.source = source }
}
public enum LiveAnchor: Sendable {
    /// 目标下方、左边对齐，放不下就贴在内侧下缘。
    case below
    /// 目标右侧、上边对齐，放不下就到左侧，再不行贴在内侧右缘。
    case trailing
}
public enum LiveFrameStyle: Sendable {
    /// 录制中与暂停。
    case solid, dashed
    /// 细框加四个角标，长截图用。
    case corners
    case hidden
}

extension Capability where Service == any LiveCaptureService { public static var liveCapture: Self { Self("service.liveCapture") } }
extension Identifier where Tag == EntryTag {
    /// 准备条。只给录制插件自己用，在清单 `surfaces` 里声明；「视频｜动图」与「打开视频…」按它查。
    public static var livePrep: Self { "livePrep" }
}
