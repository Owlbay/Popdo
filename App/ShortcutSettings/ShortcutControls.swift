import AppWords
import Contracts
import Look
import SwiftUI

extension View {
    /// 设置区里的 `ShortcutCap`、`TriggerPicker` 由快捷键页的同一个模型提供，在哪儿改都是改同一个绑定（CTL-02）。
    func shortcutControls(_ model: ShortcutModel?) -> some View {
        var cap: (@MainActor (String) -> AnyView)?, trigger: (@MainActor (TriggerPicker) -> AnyView)?
        if let model {
            cap = { AnyView(ActionKeyCap(model: model, id: ActionID(rawValue: $0))) }
            trigger = { AnyView(ActionTrigger(model: model, picker: $0)) }
        }
        return environment(\.shortcutCap, cap).environment(\.triggerPicker, trigger)
    }
}

/// 没有这个动作，或它不能绑键时不显示。
private struct ActionKeyCap: View {
    let model: ShortcutModel, id: ActionID
    var body: some View { if let row = model.row(id) { HStack(spacing: 10) { ShortcutKeyField(model: model, row: row) } } }
}
private struct ActionTrigger: View {
    let model: ShortcutModel, picker: TriggerPicker
    var body: some View {
        if let row = model.row(ActionID(rawValue: picker.action)), row.canChooseHold {
            // 没绑键时改不了，停在绑上之后会用的那一种。
            Picker(tr("按键方式"), selection: Binding { row.binding?.hold ?? model.startsHeld(row.id) } set: { model.setHold(row.id, $0) }) {
                Text(picker.hold).tag(true)
                Text(picker.press).tag(false)
            }
            .pickerStyle(.segmented).labelsHidden().controlSize(.large).fixedSize().disabled(row.binding == nil)
            .accessibilityLabel(tr("「\(row.title)」的按键方式"))
        }
    }
}
