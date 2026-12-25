import AppKit
import Contracts
import Words

/// 系统的东西都从这里进来，测试换成替身：不碰麦克风、不建识别器、不显示窗口、不等真实时间。
@MainActor struct DictationEnvironment {
    /// 每次听写新建一个。
    var capture: () -> any AudioCapture
    var engine: any SpeechEngine
    /// 开始收音后每秒一跳。
    var ticks: () -> AsyncStream<Void>
    /// 取消时提前返回。
    var wait: (Duration) async -> Void
    var preferredLanguages: () -> [String]
    /// 前台应用换了。
    var frontChanges: (@escaping @MainActor () -> Void) -> Subscription
    var surface: () -> any PanelSurface

    static var system: Self {
        Self(capture: { SystemAudioCapture() }, engine: AppleSpeechEngine(),
             ticks: {
                 AsyncStream { ticks in
                     let start = ContinuousClock.now
                     let clock = Task {
                         // 按起点算每一跳，不累积误差；45 秒的上限才准。
                         for second in 1... { do { try await Task.sleep(until: start + .seconds(second), clock: .continuous) } catch { return }; ticks.yield() }
                     }
                     ticks.onTermination = { _ in clock.cancel() }
                 }
             },
             wait: { try? await Task.sleep(for: $0) },
             preferredLanguages: { Words.systemLanguages },
             frontChanges: { body in
                 let center = NSWorkspace.shared.notificationCenter
                 // 凭据只在主线程取用一次，用来撤销。
                 nonisolated(unsafe) let token = center.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { _ in MainActor.assumeIsolated(body) }
                 return Subscription { center.removeObserver(token) }
             },
             surface: { PanelWindows() })
    }
}
