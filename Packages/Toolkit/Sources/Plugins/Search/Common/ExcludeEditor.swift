import Look
import SwiftUI
import Words

/// 「不查找」的编辑控件（画板 BaseFolderAdd）：三个勾选加一个输入框。设置页的加号与「添加目录」面板共用。
public struct ExcludeEditor: View {
    @Binding var rules: [ExcludeRule]
    @State private var text = ""
    public init(rules: Binding<[ExcludeRule]>) { _rules = rules }

    public var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            check(tr("隐藏文件夹"), [.hidden])
            check(Words.list([".git", "node_modules", ".build"]), ExcludeRule.folderNames)
            check(tr("应用包内部"), [.packages])
            HStack(spacing: 10) {
                TextField(tr("排除项"), text: $text, prompt: Text(tr("目录名或 *.后缀")).foregroundStyle(.quiet)).labelsHidden().textFieldStyle(.roundedBorder).controlSize(.large).font(.system(size: 13)).frame(width: 230)
                    .onSubmit(add).accessibilityLabel(tr("排除项"))
                Button(action: add) { Image(systemName: "plus").font(.system(size: 13)).frame(width: 28, height: 28).contentShape(.rect(cornerRadius: 8)) }
                    .buttonStyle(.plain).disabled(ExcludeRule(text) == nil).help(tr("添加排除项")).accessibilityLabel(tr("添加排除项"))
            }
        }
    }
    private func check(_ title: String, _ group: [ExcludeRule]) -> some View {
        Toggle(title, isOn: Binding { group.allSatisfy(rules.contains) } set: { isOn in
            rules = Self.set(group, isOn, in: rules)
        }).toggleStyle(.checkbox).font(.system(size: 13)).frame(height: 26)
    }
    private func add() {
        guard let rule = ExcludeRule(text) else { return }
        rules = Self.set([rule], true, in: rules)
        text = ""
    }
    /// 已有的不动，次序因此稳定。
    static func set(_ group: [ExcludeRule], _ isOn: Bool, in rules: [ExcludeRule]) -> [ExcludeRule] {
        isOn ? rules + group.filter { !rules.contains($0) } : rules.filter { !group.contains($0) }
    }
}
