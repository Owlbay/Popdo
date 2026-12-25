import Contracts
import LiveCapture
import Look
import SwiftUI
import Words

extension Identifier where Tag == ScopeTag {
    /// 录屏与录动图的结果窗。
    public static var recordResult: Self { "recordResult" }
}

/// 录制的公共部分：两个能绑键的控制，录屏与录动图共用（VID-04）。路由把它们转给正在进行的会话，会话已暂停时「暂停或继续」改发继续，
/// 所以这里没有要做的事，也从不创建实例。没有开关，`enabledByDefault` 不起作用。
@MainActor public final class RecordControls: Component {
    public nonisolated static let manifest = ComponentManifest(
        id: "record.controls", title: name("录制控制"), enabledByDefault: false,
        actions: [
            ActionDescriptor(id: "record.pause", title: name("暂停或继续"), aliases: synonyms("暂停录屏、继续录屏、暂停录制"), symbol: "pause.circle", entries: [.hotkey, .search], role: .control(.pause),
                             placement: .init(.more, 0)),
            ActionDescriptor(id: "record.stop", title: name("停止"), aliases: synonyms("停止录屏、停止录制、结束录制"), symbol: "stop.circle", entries: [.hotkey, .search], role: .control(.finish),
                             placement: .init(.more, 1)),
        ],
        optional: [Capability.liveCapture.id], symbol: "record.circle", isShared: true)
    public init(context: ComponentContext) throws(ActionError) {}
    public func perform(_ call: Invocation) async throws(ActionError) -> Content { throw .notAccepted }
    public func shutdown() async throws(ActionError) {}
}

/// 设置页「录制」里的「倒计时」。值归实时采集服务管，录屏与录动图共用一份。
public struct CountdownRow: View {
    private let service: (any LiveCaptureService)?
    @State private var countdown: LiveCountdown
    public init(_ context: SettingsContext) {
        let service = try? context.service(.liveCapture)
        self.service = service
        _countdown = State(initialValue: service?.countdown ?? .three)
    }
    public var body: some View {
        SettingsRow(.item, tr("倒计时"), minHeight: 40) {
            Picker(tr("倒计时"), selection: $countdown) { ForEach(LiveCountdown.allCases, id: \.self) { Text($0.title).tag($0) } }
                .labelsHidden().fixedSize().accessibilityLabel(tr("倒计时")).accessibilityIdentifier("record.countdown")
        }
        .onChange(of: countdown) { service?.countdown = $1 }
        .disabled(service == nil)
    }
}
