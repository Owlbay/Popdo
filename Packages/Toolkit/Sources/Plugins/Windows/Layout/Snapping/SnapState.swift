import Contracts

/// 拖动吸附此刻的样子，全由设置、授权与截屏状态算出来。只有 `listening` 时装着监听。
enum SnapState: Equatable, Sendable {
    case off
    /// 设置开着，辅助功能还没给。
    case waiting
    case listening
    /// 正在截图或录制（WIN-14）。
    case paused

    init(_ mode: SnapMode, isTrusted: @autoclosure () -> Bool, isCapturing: @autoclosure () -> Bool) {
        self = mode == .off ? .off : !isTrusted() ? .waiting : isCapturing() ? .paused : .listening
    }
    /// 菜单里打不打勾。
    var isOn: Bool { self == .listening || self == .paused }
}

/// 现在有没有在截图、长截图、录制。由登记处接上，组件不认识那几个功能；变化随 `ActionHandoff.changes` 来。
public struct CaptureProbe: Sendable {
    public let isCapturing: @MainActor @Sendable () -> Bool
    public init(isCapturing: @escaping @MainActor @Sendable () -> Bool) { self.isCapturing = isCapturing }
}
extension Capability where Service == CaptureProbe { public static var captureProbe: Self { Self("windows.captureProbe") } }
