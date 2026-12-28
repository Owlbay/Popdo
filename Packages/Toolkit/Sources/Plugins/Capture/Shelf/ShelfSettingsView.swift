import Contracts
import Look
import Observation
import SwiftUI
import Words

/// 设置区的状态。只读写偏好，不为了画自己去创建组件实例。
@MainActor @Observable final class ShelfSettingsModel {
    private(set) var settings: ShelfSettings
    /// 没存上时说一句原因。
    private(set) var failure: String?
    private let context: SettingsContext

    init(context: SettingsContext) {
        self.context = context
        settings = .load(from: context.preferences)
    }
    /// 存下来，开着的架子立即照新的来；组件关着时只存。
    func update(_ change: (inout ShelfSettings) -> Void) {
        var new = ShelfSettings.load(from: context.preferences)
        change(&new)
        do throws(ActionError) {
            try context.preferences.save(new)
            settings = new
            failure = nil
            (context.liveInstance() as? ShelfComponent)?.reload()
        } catch { failure = ShelfComponent.text(for: error) }
    }
}

/// 「截图」页里拖放架动作行之后的几行。组件关着时照常能改。
public struct ShelfSettingsView: View {
    @State private var model: ShelfSettingsModel
    public init(context: SettingsContext) { self.init(model: ShelfSettingsModel(context: context)) }
    init(model: ShelfSettingsModel) { _model = State(initialValue: model) }

    public var body: some View {
        VStack(spacing: 0) {
            row(tr("样式"), \.style, [(.cards, tr("卡片")), (.tab, tr("把手")), (.clothesline, tr("晾衣绳"))])
            if model.settings.style != .clothesline {
                row(tr("位置"), \.corner, [(.topLeft, tr("左上")), (.topRight, tr("右上")), (.bottomLeft, tr("左下")), (.bottomRight, tr("右下"))])
            }
            row(tr("自动收起"), \.timeout, [(.five, tr("5 秒")), (.ten, tr("10 秒")), (.thirty, tr("30 秒")), (.never, tr("不收起"))])
            if model.settings.style == .clothesline {
                SettingsRow(.action, tr("指针停在屏幕顶边时显示"), minHeight: 36) {
                    Toggle(tr("指针停在屏幕顶边时显示"), isOn: Binding { model.settings.showsAtTopEdge } set: { isOn in model.update { $0.showsAtTopEdge = isOn } })
                        .toggleStyle(.switch).controlSize(.small).labelsHidden().accessibilityIdentifier("shelf.edge")
                }
            }
            if let failure = model.failure { FieldFailure(failure).padding(.horizontal, 14).padding(.bottom, 6).frame(maxWidth: .infinity, alignment: .trailing) }
        }
    }
    private func row<Value: Hashable>(_ title: String, _ path: WritableKeyPath<ShelfSettings, Value>, _ choices: [(Value, String)]) -> some View {
        SettingsRow(.action, title, minHeight: 36) {
            ChoiceMenu(title, choices.map { ChoiceItem($0.0, $0.1) }, selection: model.settings[keyPath: path]) { value in
                model.update { $0[keyPath: path] = value }
            }.controlSize(.large).fixedSize()
        }
    }
}
