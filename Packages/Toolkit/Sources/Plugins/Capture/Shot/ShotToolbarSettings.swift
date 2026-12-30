import Contracts
import Look
import SwiftUI
import Words

extension Tool: Identifiable {
    static func precedes(_ a: Tool, _ b: Tool) -> Bool {
        (a.placement.tier.rawValue, a.placement.order, a.id) < (b.placement.tier.rawValue, b.placement.order, b.id)
    }

    static func grouped(_ tools: [Tool]) -> [Tool] {
        Section.allCases.flatMap { section in tools.filter { $0.section == section } }
    }
}

struct ToolbarArrangement: Codable, Equatable {
    var order: [String] = []
    var hidden: Set<String> = []

    @MainActor static func load(_ preferences: (any Preferences)?) -> Self {
        (try? preferences?.load(Self.self) { _, data in try JSONDecoder().decode(Self.self, from: data) }) ?? Self()
    }

    /// 只重排当前确实可用的按钮，新增工具按原顺序补在后面。
    func sorted(_ tools: [Tool]) -> [Tool] {
        var remaining = tools
        let known = order.compactMap { id -> Tool? in
            guard let index = remaining.firstIndex(where: { $0.id == id }) else { return nil }
            return remaining.remove(at: index)
        }
        return known + remaining
    }
}

public struct ShotToolbarSettings: View {
    private let context: SettingsContext
    @State private var showing = false

    public init(context: SettingsContext) { self.context = context }

    public var body: some View {
        SettingsRow(.action, tr("截图工具栏"), minHeight: 36) {
            Button(tr("自定义…")) { showing = true }.controlSize(.large)
        }
        .sheet(isPresented: $showing) { ArrangeTools(context: context) }
    }
}

private struct ArrangeTools: View {
    let context: SettingsContext
    let defaults: [Tool]
    @State private var tools: [Tool]
    @State private var hidden: Set<String>
    @State private var failed = false
    @Environment(\.dismiss) private var dismiss

    init(context: SettingsContext) {
        self.context = context
        let actions = context.actions(at: .selectionToolbar).map {
            Tool($0, $0.usesTarget ? .live($0.id) : .handoff($0.id, mayAsk: false))
        }
        defaults = Tool.grouped((actions + [Shot.save]).sorted(by: Tool.precedes) + Shot.retakes) + Tool.finish
        let layout = ToolbarArrangement.load(context.preferences)
        _tools = State(initialValue: layout.sorted(defaults))
        _hidden = State(initialValue: layout.hidden)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(tr("截图工具栏")).font(.headline).accessibilityAddTraits(.isHeader)
            Text(tr("拖动调整顺序，取消勾选可收到「更多」。未开启的功能暂不显示。")).foregroundStyle(.quiet)
            List {
                ForEach(tools) { tool in
                    HStack {
                        Image(systemName: "line.3.horizontal").foregroundStyle(.quiet).accessibilityHidden(true)
                        Toggle(isOn: Binding(get: { tool.section == .finish || !hidden.contains(tool.id) }, set: { on in
                            if on { hidden.remove(tool.id) } else { hidden.insert(tool.id) }
                        })) { Label(tool.title, systemImage: tool.symbol) }.toggleStyle(.checkbox).disabled(tool.section == .finish)
                        Spacer()
                        moveButton(tool, up: true)
                        moveButton(tool, up: false)
                    }
                }
                .onMove { tools.move(fromOffsets: $0, toOffset: $1) }
            }
            .frame(height: 350)
            if failed { Text(tr("没有保存工具栏顺序，请重试。")).foregroundStyle(.failure) }
            HStack {
                Button(tr("恢复默认")) { tools = defaults; hidden = [] }
                Spacer()
                Button(tr("取消")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(tr("完成")) {
                    let order = tools == defaults ? [] : tools.map(\.id)
                    do {
                        try context.preferences.save(ToolbarArrangement(order: order, hidden: hidden))
                        dismiss()
                    } catch { failed = true }
                }.keyboardShortcut(.defaultAction)
            }.controlSize(.large)
        }
        .padding(20).frame(width: 460)
    }

    private func moveButton(_ tool: Tool, up: Bool) -> some View {
        Button {
            guard let i = tools.firstIndex(of: tool), tools.indices.contains(up ? i - 1 : i + 1) else { return }
            tools.move(fromOffsets: [i], toOffset: up ? i - 1 : i + 2)
        } label: { Image(systemName: up ? "chevron.up" : "chevron.down").frame(width: 22, height: 22) }
        .buttonStyle(.borderless)
        .disabled(tool == (up ? tools.first : tools.last))
        .help(up ? tr("上移") : tr("下移"))
        .accessibilityLabel(up ? tr("上移") : tr("下移")).accessibilityValue(tool.title)
    }
}
