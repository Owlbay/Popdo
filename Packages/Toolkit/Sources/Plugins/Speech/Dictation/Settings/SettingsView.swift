import AppKit
import Contracts
import Look
import SwiftUI

/// 语音输入页里听写自己的两组。快捷键那一行由宿主按清单列在它上面。
public struct DictationSettingsView: View {
    @State private var model: DictationSettingsModel
    @Environment(\.revealAnchor) private var anchor

    public init(context: SettingsContext) { self.init(context: context, engine: AppleSpeechEngine()) }
    init(context: SettingsContext, engine: any SpeechEngine) { _model = State(initialValue: DictationSettingsModel(context, engine: engine)) }

    public var body: some View {
        VStack(spacing: cardGroupSpacing) {
            CardGroup {
                if model.hasServices { row("识别") { MenuButton(name: "识别", title: model.recognition) { model.recognitions } } }
                row("语言", DictationAnchor.language) { MenuButton(name: "语言", title: model.language) { model.languages } }
                row("麦克风", DictationAnchor.microphone) { MenuButton(name: "麦克风", title: model.input) { model.inputs } }
            }
            if model.hasInsertion {
                CardGroup {
                    row("插入到其他应用") {
                        if model.lacksAccessibility {
                            StatusMark(.warning, "缺「辅助功能」权限")
                            Button("去允许") { model.allow() }.controlSize(.large).accessibilityLabel("去允许「辅助功能」")
                        }
                        Toggle("插入到其他应用", isOn: Binding(get: { model.inserts }, set: { model.setInserts($0) }))
                            .labelsHidden().toggleStyle(.switch).controlSize(.small)
                    }
                }
            }
        }
    }
    private func row(_ title: String, _ id: String? = nil, @ViewBuilder _ control: () -> some View) -> some View {
        SettingsRow(.item, title) { HStack(spacing: 10, content: control) }
            .overlay { if let id, id == anchor { RoundedRectangle(cornerRadius: 8).strokeBorder(Color.accentColor, lineWidth: 2) } }
            .id(id ?? title)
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
                if choice.title == MenuChoice.line.title { return .separator() }
                let item = NSMenuItem(title: choice.title, action: #selector(pick), keyEquivalent: "")
                item.target = self; item.tag = index
                item.state = choice.isOn ? .on : .off
                item.subtitle = choice.detail
                return item
            }
        }
        @objc private func pick(_ item: NSMenuItem) { if shown.indices.contains(item.tag) { shown[item.tag].run() } }
    }
}
