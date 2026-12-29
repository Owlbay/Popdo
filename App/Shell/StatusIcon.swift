import AppKit
import AppWords
import Contracts

/// 菜单栏图标此刻的样子，只由会话、要不要提醒和时刻算出来，不存状态。
struct StatusIcon: Equatable {
    enum Mark { case idle, attention, recording, paused }
    var mark = Mark.idle
    /// 图形右边的时长；没有计时就是空的。
    var time = ""
    /// 旁白名。
    var label = tr("Popdo 菜单")

    /// 有几个会话在计时，取排在最前的那个，次序由 `StatusTicker` 按开始计时的先后排好。在录比「需要处理」要紧，图形让给它，旁白两样都念。
    init(sessions: [Session], needsAttention: Bool, now: ContinuousClock.Instant = .now) {
        if let session = sessions.first(where: { $0.elapsed(at: now) != nil }), let elapsed = session.elapsed(at: now) {
            let isPaused = session.status?.paused == true, title = session.noun
            mark = isPaused ? .paused : .recording
            time = ClockText.text(elapsed)
            label = isPaused ? tr("\(title.spaced)已暂停，\(Self.spoken(elapsed))") : tr("正在\(title.spacedBefore)，\(Self.spoken(elapsed))")
        } else if needsAttention { mark = .attention }
        if needsAttention { label = tr("\(label)，需要处理") }
    }
    /// 「2 分 14 秒」。写成 02:14 会被念成钟点。
    static func spoken(_ elapsed: Duration) -> String {
        let seconds = Int(elapsed.components.seconds)
        guard Words.language == .zhHans else { return Duration.seconds(seconds).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .wide).locale(Words.locale)) }
        let parts = [(seconds / 3600, "小时"), (seconds / 60 % 60, "分"), (seconds % 60, "秒")].filter { $0.0 > 0 }.map { "\($0.0) \($0.1)" }   // 不译：只在中文里用
        return parts.isEmpty ? "0 秒" : parts.joined(separator: " ")   // 不译：只在中文里用
    }
    /// 离下一个整秒还有多久。没有在走的计时就是 nil，也就不用定时器。
    static func untilNextSecond(_ sessions: [Session], now: ContinuousClock.Instant = .now) -> Duration? {
        guard let elapsed = sessions.lazy.filter({ $0.status?.paused != true }).compactMap({ $0.elapsed(at: now) }).first else { return nil }
        return .seconds(elapsed.components.seconds + 1) - elapsed
    }
}

extension Session {
    /// 动作名是命令，英文的「Record Screen」不能说成一件正在进行的事；命令与名词同字的（长截图、听写）不列。中文两边一样。
    private static let nouns: [ActionID: String] = [
        "record.video.start": tr(key: .init("recording.screen", defaultValue: "录屏", comment: "正在进行的那件事，不是命令")),
        "record.gif.start": tr(key: .init("recording.gif", defaultValue: "录动图", comment: "正在进行的那件事，不是命令")),
    ]
    /// 菜单、图标旁白和提示窗里，进行中的这件事叫什么。
    var noun: String { Self.noun(of: action) }
    static func noun(of action: ActionDescriptor) -> String { nouns[action.id] ?? action.title }
    /// 计时到了多少；暂停时停在原处。没有计时、已在收尾的是 nil：红点只在真的在录时亮。
    func elapsed(at now: ContinuousClock.Instant = .now) -> Duration? {
        guard !isWindingUp, let status, let clock = status.clock else { return nil }
        guard !status.paused, let since = clock.runningSince else { return clock.elapsed }
        return clock.elapsed + max(.zero, now - since)
    }
}

/// 让图标跟着会话走。会话一变就重算；有计时在走才另外每秒算一次，别的时候没有定时器。
@MainActor final class StatusTicker {
    private(set) var timer: Timer?
    private var changes: Subscription?
    /// 在计时的会话，按开始计时的先后。会话列表按的是按下的先后：先打开录屏准备条、再听写，先开始的是听写。
    private var timed: [InvocationID] = []
    private let center: any CommandCenter, needsAttention: () -> Bool, show: (StatusIcon) -> Void

    init(center: any CommandCenter, needsAttention: @escaping () -> Bool, show: @escaping (StatusIcon) -> Void) {
        self.center = center; self.needsAttention = needsAttention; self.show = show
        changes = center.changes.observe { [weak self] in self?.refresh() }
        refresh()
    }
    func stop() { changes = nil; timer?.invalidate(); timer = nil }

    func refresh() {
        let running = center.sessions.filter { $0.elapsed() != nil }
        timed = timed.filter { id in running.contains { $0.id == id } } + running.map(\.id).filter { !timed.contains($0) }
        let sessions = timed.compactMap { id in running.first { $0.id == id } }
        timer?.invalidate(); timer = nil
        // 每次只定到下一个整秒，暂停再继续也对得上；晚一点点，免得还差几微秒时算成上一秒。
        if let wait = StatusIcon.untilNextSecond(sessions) {
            let next = Timer(timeInterval: wait / .seconds(1) + 0.02, repeats: false) { [weak self] _ in MainActor.assumeIsolated { self?.refresh() } }
            RunLoop.main.add(next, forMode: .common)   // 菜单开着时也要走
            timer = next
        }
        show(StatusIcon(sessions: sessions, needsAttention: needsAttention()))
    }
}
