import Contracts
import Hotkeys
import Look
import SwiftUI

/// 「快捷键」：全局键可改，界面内的固定键只读（CTL-02）。按类别分组，恢复默认按功能。
struct ShortcutsPage: View {
    @Bindable var model: ShortcutModel
    @FocusState private var isListFocused: Bool
    /// 递增一次就把焦点放进查找框。
    @State private var searchRequests = 0
    @State private var isShowingFixed = false

    var body: some View {
        Group {
            if isShowingFixed { FixedKeysPage(groups: model.fixed) { isShowingFixed = false } } else { main }
        }
        .onAppear { model.start() }
        .onDisappear { model.stop() }
        .sheet(item: $model.batch) { ShortcutBatchView(model: model, batch: $0) }
    }

    private var main: some View {
        ScrollViewReader { proxy in
            VStack(spacing: 0) {
                header
                if model.visibleGroups.isEmpty && model.visibleFixed.isEmpty {
                    Text("没有结果").foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView { list.padding(EdgeInsets(top: 4, leading: 24, bottom: 24, trailing: 24)) }
                }
            }
            .onChange(of: model.selection) { if let id = model.selection { proxy.scrollTo(id) } }
            .onAppear {
                guard let id = model.selection else { return }
                // 从功能详情过来时定位到那个组件；列表要先排好才滚得动。
                Task { proxy.scrollTo(id, anchor: .center); isListFocused = true }
            }
        }
        .background { KeyCapture(recorder: model.recorder) }
    }

    private var header: some View {
        HStack(spacing: 12) {
            Text("快捷键").font(.system(size: 20, weight: .semibold)).accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            ShortcutSearchField(text: $model.query, focusRequests: searchRequests) {
                isListFocused = true
                // 只在从查找框过来时补选第一行。不能跟着列表的焦点补：鼠标按下也会让列表得到焦点，滚回顶部后松手就点空了。
                if model.selection == nil { model.moveSelection(0) }
            }.frame(width: 190, height: 28)
            Menu {
                Group {
                    Button { model.recorder.cancel(); isShowingFixed = true } label: { Label("固定按键", systemImage: "keyboard") }
                    Divider()
                    Menu {
                        ForEach(model.groups) { group in Button("\(group.title)…") { model.previewDefaults(of: group) }.disabled(group.isDefault) }
                    } label: { Label("恢复一项功能的默认", systemImage: "arrow.uturn.backward") }
                    Button { model.previewDefaults() } label: { Label("全部恢复默认…", systemImage: "arrow.uturn.backward") }
                        .disabled(model.groups.allSatisfy(\.isDefault))
                }.labelStyle(.titleAndIcon)   // 写在里面：写在 Menu 外面时 macOS 27 仍把图标藏起来
            } label: { Image(systemName: "ellipsis").font(.system(size: 14)).frame(width: 28, height: 28).contentShape(.rect) }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()   // `.borderless` 会丢掉 28×28 的外框
                .help("更多").accessibilityLabel("更多")
        }
        .padding(.horizontal, 24).frame(height: 60)
        .background { Button("查找") { searchRequests += 1 }.keyboardShortcut("f").hidden() }
    }

    private var list: some View {
        VStack(alignment: .leading, spacing: cardGroupSpacing) {
            if model.isRecovering { WarningBar("恢复模式，功能都没有运行") {} }
            if model.isDamaged {
                WarningBar("快捷键设置读不出来") { Button("去处理") { model.openPlugins(nil) } }.help("现在从空白开始，原来的设置还留着。")
            }
            if !model.suggestions.isEmpty && model.query.isEmpty { suggestions }
            ForEach(model.visibleGroups) { group in
                CardGroup(group.title) { ForEach(group.rows) { ShortcutRowView(model: model, row: $0, isListFocused: $isListFocused).id($0.id) } }
            }
            if model.query.isEmpty {
                if !model.orphans.isEmpty {
                    CardGroup("已失效的记录") { ForEach(model.orphans) { OrphanRow(model: model, orphan: $0) } }
                }
            } else {
                ForEach(model.visibleFixed) { FixedKeyCard(group: $0, title: "固定按键 · \($0.title)") }
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .contentShape(.rect)
        .focusable().focusEffectDisabled().focused($isListFocused)
        .accessibilityElement(children: .contain).accessibilityLabel("快捷键")
        // 不依赖系统的「键盘导航」设置。录入期间按键已被截走，不会到这里。
        .onKeyPress(.upArrow) { model.moveSelection(-1); return .handled }
        .onKeyPress(.downArrow) { model.moveSelection(1); return .handled }
        .onKeyPress(.return) { act(model.begin) }
        // ⌫ 实际送来的是 U+007F，而 `.delete` 只认 U+0008。
        .onKeyPress(keys: ["\u{7F}", .delete, .deleteForward]) { _ in act(model.clear) }
    }
    private func act(_ body: (ActionID) -> Void) -> KeyPress.Result {
        guard let id = model.selection else { return .ignored }
        body(id)
        return .handled
    }

    private var suggestions: some View {
        HStack(spacing: 10) {
            Image(systemName: "keyboard").foregroundStyle(.secondary).accessibilityHidden(true)
            Text("有 \(model.suggestions.count) 个建议的快捷键还没启用")
            Spacer(minLength: 8)
            Button("一键采用…") { model.previewSuggestions() }
        }
        .font(.system(size: 13)).padding(.horizontal, 14).frame(minHeight: 38)
        .help(model.suggestions.map { "\($0.title) \($0.suggestion!.combo.displayText)" }.joined(separator: "，"))
    }
}

private struct ShortcutRowView: View {
    let model: ShortcutModel, row: ShortcutRow
    let isListFocused: FocusState<Bool>.Binding
    private var isSelected: Bool { model.selection == row.id }

    var body: some View {
        SettingsRow(.shortcut, row.title, symbol: row.symbol) {
            if case .paused(let reason?, let component) = row.status, model.recording != row.id {
                Text(reason).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
                if let component { Button { model.openPlugins(component) } label: { Text("去开启").font(.system(size: 12)) }.accessibilityLabel("\(reason)，去开启") }
            }
            ShortcutKeyField(model: model, row: row)
        }
        .background {
            if isSelected {
                RoundedRectangle(cornerRadius: 8).fill(isListFocused.wrappedValue ? AnyShapeStyle(.tint.opacity(0.16)) : AnyShapeStyle(.quaternary.opacity(0.6))).padding(2)
            }
        }
        .contentShape(.rect)
        .onTapGesture { model.selection = row.id; isListFocused.wrappedValue = true }
        .contextMenu { KeyCommandList(sections: model.menu(for: row)) }
        .help([row.detail, row.blocked].compactMap(\.self).joined(separator: "\n"))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(row.title).accessibilityValue(row.detail)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
/// 接在同一份绑定上的键帽：录到就绑定，保存过的键没有生效时在左边说明。
struct ShortcutKeyField: View {
    let model: ShortcutModel, row: ShortcutRow
    private var isPaused: Bool { if case .paused = row.status { true } else { false } }
    var body: some View {
        if case .conflicted(let reason) = row.status, model.recording != row.id, model.recorder.failure?.id != row.id {
            KeyMessage(reason).help("这个快捷键没有生效，菜单和搜索照常可用。")
        }
        KeyField(title: row.title, id: row.id, binding: row.binding, recorder: model.recorder, menu: model.menu(for: row), isPaused: isPaused)
    }
}
private struct OrphanRow: View {
    let model: ShortcutModel, orphan: OrphanShortcut
    private var menu: [[KeyCommand]] { [[model.clearing(orphan.id)]] }
    var body: some View {
        SettingsRow(.shortcut, orphan.id.rawValue) {
            KeyMenu(text: orphan.combo.displayText, menu: menu)
                .accessibilityLabel("失效记录 \(orphan.id.rawValue)").accessibilityValue(orphan.combo.spokenText)
        }
        .contentShape(.rect)
        .contextMenu { KeyCommandList(sections: menu) }
        .help("这个动作已经不存在，快捷键不起作用。")
    }
}

/// 固定按键：两列，只读。
struct FixedKeysPage: View {
    let groups: [FixedKeyGroup], back: () -> Void
    /// 依次排进两列，取较高那列最矮的分法。组名与间距约占一行半。
    static func columns(_ groups: [FixedKeyGroup]) -> [[FixedKeyGroup]] {
        func height(_ part: ArraySlice<FixedKeyGroup>) -> Double { part.reduce(0) { $0 + Double($1.rows.count) + 1.5 } }
        let cut = groups.indices.min { max(height(groups[..<$0]), height(groups[$0...])) < max(height(groups[..<$1]), height(groups[$1...])) } ?? 0
        return [Array(groups[..<cut]), Array(groups[cut...])]
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Button(action: back) { Image(systemName: "chevron.left").font(.system(size: 15, weight: .medium)).frame(width: 28, height: 28).contentShape(.rect) }
                    .buttonStyle(.plain).keyboardShortcut(.cancelAction).padding(.leading, -8)
                    .help("返回快捷键").accessibilityLabel("返回快捷键")
                Text("固定按键").font(.system(size: 20, weight: .semibold)).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 24).frame(height: 60)
            ScrollView {
                HStack(alignment: .top, spacing: 20) {
                    ForEach(Array(Self.columns(groups).enumerated()), id: \.offset) { _, column in
                        VStack(spacing: cardGroupSpacing) { ForEach(column) { FixedKeyCard(group: $0, title: $0.title) } }.frame(maxWidth: .infinity)
                    }
                }.padding(EdgeInsets(top: 4, leading: 24, bottom: 24, trailing: 24))
            }
        }
    }
}
private struct FixedKeyCard: View {
    let group: FixedKeyGroup, title: String
    var body: some View {
        CardGroup(title) {
            ForEach(group.rows) { row in
                SettingsRow(.item, row.title, minHeight: 34) { ForEach(row.combos, id: \.self) { KeyCap($0.displayText) } }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(row.title)，\(row.combos.map(\.spokenText).joined(separator: "、"))，固定，不能修改")
            }
        }
    }
}

/// 批量修改的确认与结果。
struct ShortcutBatchView: View {
    let model: ShortcutModel, batch: ShortcutBatch
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(batch.title).font(.system(size: 15, weight: .semibold)).accessibilityAddTraits(.isHeader)
            // 每行 42 加分隔线，最多露出 8 行，其余滚动。
            ScrollView { CardGroup { ForEach(batch.items, content: row) } }.frame(height: CGFloat(min(batch.items.count, 8)) * 43 - 1)
            HStack(spacing: 8) {
                Spacer()
                if batch.isDone {
                    Button("关闭") { model.batch = nil }.keyboardShortcut(.defaultAction)
                } else {
                    Button("取消", role: .cancel) { model.batch = nil }.keyboardShortcut(.cancelAction)
                    Button("\(batch.verb) \(batch.count) 项") { model.confirmBatch() }.keyboardShortcut(.defaultAction).disabled(batch.count == 0)
                }
            }.controlSize(.large)
        }
        .padding(20).frame(width: 500)
    }
    private func row(_ item: ShortcutBatch.Item) -> some View {
        HStack(spacing: 10) {
            Text(item.title).font(.system(size: 13)).lineLimit(1).frame(minWidth: 96, alignment: .leading)
            Group { if let old = item.old { KeyCap(old.displayText) } else { Text("未设置").foregroundStyle(.secondary) } }.frame(minWidth: 72, alignment: .leading)
            Image(systemName: "chevron.right").font(.system(size: 10, weight: .medium)).foregroundStyle(.secondary).frame(width: 14)
            if let new = item.new { KeyCap(new.displayText) } else { Text("清除").foregroundStyle(.secondary) }
            Spacer(minLength: 0)
            if let failure = item.failure { KeyMessage(item.old == nil ? "被占用" : "被占用，保留原键").help(failure) }
        }
        .font(.system(size: 12)).padding(.horizontal, 14).frame(minHeight: 42)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(item.title)，从 \(item.old?.spokenText ?? "未设置") 改为 \(item.new?.spokenText ?? "清除")\(item.failure.map { "，改不了：\($0)" } ?? "")")
    }
}
