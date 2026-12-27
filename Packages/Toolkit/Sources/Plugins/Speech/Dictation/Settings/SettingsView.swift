import AppKit
import Contracts
import Look
import SwiftUI
import Words

/// 语音输入页里听写自己的两组。快捷键那一行由宿主按清单列在它上面。
public struct DictationSettingsView: View {
    @State private var model: DictationSettingsModel
    @Environment(\.revealAnchor) private var anchor

    public init(context: SettingsContext) { self.init(context: context, engine: AppleSpeechEngine()) }
    init(context: SettingsContext, engine: any SpeechEngine) { self.init(model: DictationSettingsModel(context, engine: engine)) }
    init(model: DictationSettingsModel) { _model = State(initialValue: model) }

    public var body: some View {
        VStack(spacing: cardGroupSpacing) {
            CardGroup {
                if model.hasServices {
                    row(tr(key: .init("dictation.recognition", defaultValue: "识别", comment: "听写用哪一家识别"))) {
                        ChoiceMenu(tr(key: .init("dictation.recognition", defaultValue: "识别", comment: "听写用哪一家识别")), model.recognitions, selection: model.recognition, placeholder: Tip.noService.text,
                                   command: .init(tr("服务设置…")) { model.openServices() }) { model.recognition = $0 }.fixedSize()
                    }
                }
                row(tr("语言"), DictationAnchor.language) { MenuButton(name: tr("语言"), title: model.language) { model.languages } }
                row(tr("麦克风"), DictationAnchor.microphone) { MenuButton(name: tr("麦克风"), title: model.input) { model.inputs } }
            }
            if model.hasInsertion {
                CardGroup {
                    row(tr("插入到其他应用")) {
                        if model.lacksAccessibility {
                            StatusMark(.warning, tr("缺「\(Permission.accessibility.shortName)」权限"))
                            Button(tr("去允许")) { model.allow() }.accessibilityLabel(tr("去允许「\(Permission.accessibility.shortName)」"))
                        }
                        Toggle(tr("插入到其他应用"), isOn: Binding(get: { model.inserts }, set: { model.setInserts($0) }))
                            .labelsHidden().toggleStyle(.switch).controlSize(.small)
                    }
                }
            }
        }
    }
    private func row(_ title: String, _ id: String? = nil, @ViewBuilder _ control: () -> some View) -> some View {
        SettingsRow(.item, title) { HStack(spacing: 10, content: control).controlSize(.large) }
            .overlay { if let id, id == anchor { RoundedRectangle(cornerRadius: 8).strokeBorder(Color.accentColor, lineWidth: 2) } }
            .id(id ?? title)
    }
}

/// 按键方式，由宿主接在快捷键那一行后面。改的是与快捷键页同一个绑定。
public struct DictationTriggerRow: View {
    public init() {}
    public var body: some View {
        SettingsRow(.item, tr("按键方式")) { TriggerPicker(action: DictationComponent.start.rawValue, hold: tr("按住说话"), press: tr("点按开始和停止")) }
    }
}

/// 系统的弹出菜单，打开时才问有哪些项。
struct MenuButton: NSViewRepresentable {
    let name: String, title: String, choices: () -> [MenuChoice]

    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeNSView(context: Context) -> NSPopUpButton {
        let button = NSPopUpButton(frame: .zero, pullsDown: false)
        button.controlSize = .large
        button.font = .systemFont(ofSize: 13)
        (button.cell as? NSPopUpButtonCell)?.usesItemFromMenu = false   // 菜单打开前是空的，字另给
        button.menu?.delegate = context.coordinator
        button.menu?.autoenablesItems = false
        button.setAccessibilityLabel(name)
        button.setContentHuggingPriority(.required, for: .horizontal)
        return button
    }
    func updateNSView(_ button: NSPopUpButton, context: Context) {
        context.coordinator.choices = choices
        (button.cell as? NSPopUpButtonCell)?.menuItem = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        button.setAccessibilityValue(title)
        button.invalidateIntrinsicContentSize()
    }

    @MainActor final class Coordinator: NSObject, NSMenuDelegate {
        var choices: () -> [MenuChoice] = { [] }
        private var shown: [MenuChoice] = []

        func menuNeedsUpdate(_ menu: NSMenu) {
            shown = choices()
            menu.items = shown.enumerated().map { index, choice in
                let item = NSMenuItem(title: choice.title, action: #selector(pick), keyEquivalent: "")
                item.target = self; item.tag = index
                item.state = choice.isOn ? .on : .off
                return item
            }
        }
        @objc private func pick(_ item: NSMenuItem) { if shown.indices.contains(item.tag) { shown[item.tag].run() } }
    }
}
