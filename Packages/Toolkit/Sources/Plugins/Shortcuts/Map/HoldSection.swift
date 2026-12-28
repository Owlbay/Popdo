import Contracts
import Look
import SwiftUI
import Words

/// 本组件存的全部东西。
struct MapSettings: Codable, Equatable {
    /// 长按 ⌘ 显示整表。
    var holdsCommand = false

    init(holdsCommand: Bool = false) { self.holdsCommand = holdsCommand }
    /// 以前存的是各组展开与否，没有这一项，读成关。
    init(from decoder: any Decoder) throws { holdsCommand = try decoder.container(keyedBy: CodingKeys.self).decodeIfPresent(Bool.self, forKey: .holdsCommand) ?? false }

    /// 没存过、读不出来都算关；读不出来的原数据由宿主另存着。
    @MainActor static func load(from preferences: (any Preferences)?) -> Self { ((try? preferences?.load(Self.self) { _, _ in throw ActionError.stale }) ?? nil) ?? Self() }
}

/// 功能页上「长按 ⌘ 显示」那一行，由宿主接在「全部快捷键」下面（画板 SheetSettings）。
public struct MapHoldSection: View {
    @State private var model: HoldModel
    public init(_ context: SettingsContext) { _model = State(initialValue: HoldModel(context)) }

    public var body: some View {
        VStack(spacing: 0) {
            SettingsRow(.item, tr("长按 ⌘ 显示"), minHeight: 42) {
                Toggle(tr("长按 ⌘ 显示"), isOn: Binding { model.isOn } set: { model.set($0) }).labelsHidden().toggleStyle(.switch).controlSize(.small)
            } detail: { Text(tr("按住不放出现，松开收起")) }
            if model.needsPermission {
                HStack(spacing: 10) {
                    StatusMark(.warning, tr("需要「\(Permission.accessibility.shortName)」权限"))
                    Spacer(minLength: 0)
                    Button(tr("去允许")) { model.allow() }.controlSize(.large).accessibilityLabel(tr("去允许「\(Permission.accessibility.shortName)」"))
                }.padding(EdgeInsets(top: 0, leading: 14, bottom: 8, trailing: 14))
            }
        }
        .onAppear { model.watch() }.onDisappear { model.leave() }
    }
}

/// 只读写设置，不为了画自己去创建组件实例。
@MainActor @Observable final class HoldModel {
    private(set) var isOn: Bool
    /// 开着却没有权限。功能关着时不说。
    private(set) var needsPermission: Bool
    private let context: SettingsContext
    @ObservationIgnored private var subscriptions: [Subscription] = []

    init(_ context: SettingsContext) {
        self.context = context
        isOn = MapSettings.load(from: context.preferences).holdsCommand
        needsPermission = false
        refresh()
    }
    func watch() {
        subscriptions = [context.changes, context.permissions.changes].map { $0.observe { [weak self] in self?.refresh() } }
        refresh()
    }
    func leave() { subscriptions = [] }
    private func refresh() {
        let isOn = MapSettings.load(from: context.preferences).holdsCommand, needsPermission = isOn && context.isEnabled && !context.permissions.isGranted(.accessibility)
        if isOn != self.isOn { self.isOn = isOn }
        if needsPermission != self.needsPermission { self.needsPermission = needsPermission }
    }

    /// 先存，再请求权限，再让组件对齐。没给也照开，授权后监听自己开始。
    func set(_ isOn: Bool) {
        try? context.preferences.save(MapSettings(holdsCommand: isOn))
        refresh()
        // 功能关着时不问，也没有谁要对齐：开启后由宿主发起。
        guard context.isEnabled else { return }
        Task { [context, needsPermission] in   // 不拿着自己：请求期间离开了这一页，也要对齐
            if needsPermission { _ = try? await context.permissions.request(.accessibility) }
            // 请求期间可能又关了。关着又没有实例，就不为对齐建一个。
            guard MapSettings.load(from: context.preferences).holdsCommand || context.liveInstance() != nil else { return }
            _ = try? await context.perform(MapComponent.sync)
        }
    }
    /// 与打开开关时同一个说明窗；问过没给的，由它带去系统设置。
    func allow() { Task { [context] in _ = try? await context.permissions.request(.accessibility) } }
}
