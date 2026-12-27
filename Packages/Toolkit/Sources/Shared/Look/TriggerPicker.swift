import SwiftUI
import Words

private struct TriggerPickerKey: EnvironmentKey { static let defaultValue: (@MainActor (TriggerPicker) -> AnyView)? = nil }
extension EnvironmentValues {
    /// 宿主提供某个动作的按键方式控件，改的是与快捷键页同一个绑定。与 `shortcutCap` 一样，只在设置窗的最外层给一次。
    public var triggerPicker: (@MainActor (TriggerPicker) -> AnyView)? {
        get { self[TriggerPickerKey.self] }
        set { self[TriggerPickerKey.self] = newValue }
    }
}

/// 某个动作的快捷键是按住还是按一下。没有宿主时（预览、测试），或动作只支持一种时，不显示。
public struct TriggerPicker: View {
    public let action: String, hold: String, press: String
    @Environment(\.triggerPicker) private var provide
    /// - Parameters:
    ///   - hold: 「按住」那一段的字，如「按住说话」，nil 写「按住」。
    ///   - press: 「按一下」那一段的字，nil 写「按一下」。
    public init(action: String, hold: String? = nil, press: String? = nil) { self.action = action; self.hold = hold ?? tr("按住"); self.press = press ?? tr("按一下") }

    public var body: some View { if let provide { provide(self) } }
}
