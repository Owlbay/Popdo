import Contracts
import Hotkeys
import SwiftUI

/// 「快捷键与入口」：全局键可改，界面内的固定键只读（CTL-02）。
struct ShortcutsPage: View {
    @Bindable var model: ShortcutModel
    @FocusState private var isListFocused: Bool
    /// 递增一次就把焦点放进查找框。
    @State private var searchRequests = 0

    var body: some View {
        ScrollViewReader { proxy in
            content
                .safeAreaInset(edge: .top, spacing: 0) { header }
                .safeAreaInset(edge: .bottom, spacing: 0) { footer }
                .onAppear {
                    model.start()
                    guard let id = model.selection else { return }
                    // 从插件详情过来时定位到那个组件；列表要先排好才滚得动。
                    Task { proxy.scrollTo(id, anchor: .center); isListFocused = true }
                }
        }
        .background { KeyCapture(model: model) }
        .onDisappear { model.stop() }
        .sheet(item: $model.batch) { ShortcutBatchView(model: model, batch: $0) }
    }

    @ViewBuilder private var content: some View {
        let groups = model.visibleGroups, fixed = model.visibleFixed
        if groups.isEmpty && fixed.isEmpty {
            ContentUnavailableView {
                Label("没有找到「\(model.query)」", systemImage: "keyboard")
            } description: { Text("可以按命令、插件的名称查找，也可以输入按键，例如 ⌃⌘J、ctrl cmd J 或 回车。") } actions: {
                Button("清除查找") { model.query = "" }
            }.frame(maxHeight: .infinity)
        } else {
            List(selection: $model.selection) {
                ForEach(groups) { group in
                    Section {
                        ForEach(group.rows) { ShortcutRowView(model: model, row: $0).tag($0.id) }
                    } header: {
                        HStack {
                            Text(group.title)
                            Spacer()
                            // 查找时只看得见一部分，恢复却会动到整组，所以取完整的那一组。
                            if let whole = model.groups.first(where: { $0.id == group.id }) {
                                Button("恢复默认…") { model.previewDefaults(of: whole) }.controlSize(.small).disabled(whole.isDefault)
                                    .accessibilityLabel("把「\(group.title)」的快捷键恢复为默认")
                            }
                        }
                    }
                }
                if !model.orphans.isEmpty && model.query.isEmpty {
                    Section("已失效的记录") {
                        ForEach(model.orphans) { orphan in
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(orphan.id.rawValue)
                                    Text("这个命令已经不存在，绑定留着但不起作用。").font(.callout).foregroundStyle(.secondary)
                                }.accessibilityElement(children: .combine)
                                Spacer()
                                Text(orphan.combo.displayText).foregroundStyle(.secondary)
                                Button("清除") { model.clear(orphan.id) }.accessibilityLabel("清除失效记录 \(orphan.id.rawValue)")
                            }.selectionDisabled()
                        }
                    }
                }
                ForEach(fixed) { group in
                    Section("固定按键 · \(group.title)") {
                        ForEach(group.rows) { row in
                            HStack {
                                Text(row.title)
                                Spacer()
                                Text(row.combo.displayText).foregroundStyle(.secondary)
                            }
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel("\(row.title)，\(row.combo.spokenText)，固定，不能修改")
                            .selectionDisabled()
                        }
                    }
                }
            }
            .listStyle(.inset)
            .focused($isListFocused)
            .accessibilityLabel("快捷键")
            // 不依赖系统的「键盘导航」设置。录入期间按键已被截走，不会到这里。
            .onKeyPress(.return) { act(model.begin) }
            // ⌫ 实际送来的是 U+007F，而 `.delete` 只认 U+0008。
            .onKeyPress(keys: ["\u{7F}", .delete, .deleteForward]) { _ in act(model.clear) }
        }
    }
    private func act(_ body: (ActionID) -> Void) -> KeyPress.Result {
        guard let id = model.selection else { return .ignored }
        body(id)
        return .handled
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            if model.isDamaged {
                banner("exclamationmark.triangle", "快捷键设置无法读取", "现在从空白开始，原来的数据还留着，可在插件中心处理。") {
                    Button("前往插件中心") { model.openPlugins(nil) }
                }
            }
            let suggestions = model.suggestions
            if !suggestions.isEmpty {
                banner("keyboard", "有 \(suggestions.count) 个建议的快捷键还没启用",
                       suggestions.map { "\($0.title) \($0.suggestion!.combo.displayText)" }.joined(separator: "，")) {
                    Button("一键采用…") { model.previewSuggestions() }
                }
            }
            HStack(spacing: 12) {
                Text("选中后按回车录入，按 ⌫ 清除").font(.callout).foregroundStyle(.secondary).lineLimit(1)
                Spacer(minLength: 0)
                ShortcutSearchField(text: $model.query, focusRequests: searchRequests) { isListFocused = true }.frame(width: 220)
            }
            .background { Button("查找") { searchRequests += 1 }.keyboardShortcut("f").hidden() }
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
        .background(.bar)
        .overlay(alignment: .bottom) { Divider() }
    }
    private func banner(_ symbol: String, _ title: String, _ text: String, @ViewBuilder button: () -> some View) -> some View {
        HStack(spacing: 10) {
            Image(systemName: symbol).font(.title3).foregroundStyle(.tint).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).fontWeight(.medium)
                Text(text).font(.callout).foregroundStyle(.secondary).lineLimit(2)
            }.accessibilityElement(children: .combine)
            Spacer(minLength: 8)
            button()
        }
        .padding(10)
        .background(.tint.opacity(0.1), in: .rect(cornerRadius: 8))
    }
    private var footer: some View {
        Text("系统只会报告一部分占用。录入时按了没有反应，或设好后系统、别的应用也有动作，说明组合已被占用，请换一个。")
            .font(.callout).foregroundStyle(.secondary)
            .lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16).padding(.vertical, 8)
            .background(.windowBackground)
            .overlay(alignment: .top) { Divider() }
    }
}

private struct ShortcutRowView: View {
    let model: ShortcutModel, row: ShortcutRow
    private var isRecording: Bool { model.recording == row.id }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 10) {
                Image(systemName: row.symbol).frame(width: 22).foregroundStyle(.secondary).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(row.title)
                    Text(row.detail).font(.callout).foregroundStyle(.secondary).lineLimit(1)
                }.accessibilityElement(children: .combine)
                Spacer(minLength: 8)
                status
                keyButton
                more
            }
            if isRecording {
                Text("按下新的组合键后松开。Esc 取消，⌫ 清除。").font(.callout).foregroundStyle(.secondary).padding(.leading, 32)
            }
            if let notice = model.notice, notice.id == row.id {
                message(notice.text, notice.isFault ? "exclamationmark.triangle.fill" : "checkmark.circle", isFault: notice.isFault)
            } else if case .conflicted(let reason) = row.status {
                message("快捷键没有生效：\(reason)。菜单和搜索照常可用。", "exclamationmark.triangle.fill", isFault: true)
            } else if let blocked = row.blocked {
                message(blocked, "info.circle", isFault: false)
            }
        }.padding(.vertical, 4)
    }

    private func message(_ text: String, _ symbol: String, isFault: Bool) -> some View {
        HStack {
            Label { Text(text) } icon: { Image(systemName: symbol).foregroundStyle(isFault ? .orange : .secondary).accessibilityHidden(true) }
                .font(.callout).foregroundStyle(isFault ? .primary : .secondary)
            if case .conflicted = row.status {
                Button("重试") { model.retry(row.id) }.controlSize(.small).accessibilityLabel("再试一次「\(row.title)」的快捷键")
            }
        }.padding(.leading, 32)
    }
    @ViewBuilder private var status: some View {
        switch row.status {
        case .active, .conflicted: EmptyView()
        case .unbound: Text("未绑定").font(.callout).foregroundStyle(.secondary).accessibilityHidden(true)   // 旁边的按钮会念
        case .paused(let reason, let component):
            Text(reason).font(.callout).foregroundStyle(.secondary).lineLimit(1)
            if let component {
                Button("前往启用") { model.openPlugins(component) }.controlSize(.small)
                    .accessibilityLabel("\(reason)，前往插件中心启用")
            }
        }
    }
    private var keyButton: some View {
        Button { isRecording ? model.cancel() : model.begin(row.id) } label: {
            Text(keyText).fontWeight(row.binding == nil && !isRecording ? .regular : .medium)
                .foregroundStyle(row.binding == nil || isRecording && model.pending == nil ? .secondary : .primary)
                .frame(minWidth: 84)
        }
        .overlay { if isRecording { RoundedRectangle(cornerRadius: 6).strokeBorder(.tint, lineWidth: 2) } }
        .help(isRecording ? "取消录入" : "录入新的组合键")
        .accessibilityLabel("「\(row.title)」的快捷键")
        .accessibilityValue(isRecording ? "正在录入" : row.binding.map { $0.combo.spokenText + ($0.hold ? "，按住" : "") } ?? "未绑定")
        .accessibilityHint(isRecording ? "取消录入" : "录入新的组合键")
    }
    private var keyText: String {
        if isRecording { return model.pending?.displayText ?? "按下组合键" }
        guard let binding = row.binding else { return "录入" }
        return binding.hold ? "按住 \(binding.combo.displayText)" : binding.combo.displayText
    }
    private var more: some View {
        Menu {
            if let suggestion = row.suggestion {
                Button("恢复建议键 \(suggestion.combo.displayText)") { model.restore(row.id) }.disabled(row.binding == suggestion)
            }
            Button("清除") { model.clear(row.id) }.disabled(row.binding == nil)
            if row.canChooseHold {
                Divider()
                Picker("触发方式", selection: Binding(get: { row.binding?.hold ?? false }, set: { model.setHold(row.id, $0) })) {
                    Text("按一下").tag(false)
                    Text("按住时进行，松开结束").tag(true)
                }.pickerStyle(.inline).disabled(row.binding == nil)
            }
        } label: { Image(systemName: "ellipsis.circle") }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .accessibilityLabel("「\(row.title)」快捷键的更多操作")
    }
}

/// 批量修改的确认与结果。
struct ShortcutBatchView: View {
    let model: ShortcutModel, batch: ShortcutBatch
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(batch.title).font(.headline)
            Text(batch.isDone ? "下面标出的没有改成，仍是原来的设置；其余已经生效。"
                 : "确认后才会修改。" + (batch.items.contains { $0.failure != nil } ? "标出的几项不能改，会保留原来的设置。" : "系统不接受的会保留原来的设置。"))
                .font(.callout).foregroundStyle(.secondary)
            List(batch.items) { item in
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Image(systemName: item.failure != nil ? "exclamationmark.triangle.fill" : batch.isDone ? "checkmark.circle" : "arrow.right.circle")
                            .foregroundStyle(item.failure != nil ? .orange : .secondary).accessibilityHidden(true)
                        Text(item.title)
                        Spacer()
                        Text("\(text(item.old)) → \(text(item.new))").foregroundStyle(.secondary).strikethrough(item.failure != nil)
                    }
                    if let failure = item.failure { Text("\(failure)保留\(item.old == nil ? "未绑定" : "原来的 \(text(item.old))")。").font(.callout).foregroundStyle(.secondary).padding(.leading, 24) }
                }
                .padding(.vertical, 2)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(item.title)，从 \(item.old?.spokenText ?? "未绑定") 改为 \(item.new?.spokenText ?? "未绑定")\(item.failure.map { "，没有改：\($0)" } ?? "")")
            }
            .listStyle(.bordered).frame(minHeight: 160)
            HStack {
                Spacer()
                if batch.isDone {
                    Button("好") { model.batch = nil }.keyboardShortcut(.defaultAction)
                } else {
                    Button("取消", role: .cancel) { model.batch = nil }.keyboardShortcut(.cancelAction)
                    Button("应用") { model.confirmBatch() }.keyboardShortcut(.defaultAction).disabled(!batch.hasWork)
                }
            }
        }
        .padding(20).frame(width: 460, height: 340)
    }
    private func text(_ combo: KeyCombo?) -> String { combo?.displayText ?? "未绑定" }
}
