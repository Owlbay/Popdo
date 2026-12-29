import AppWords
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
    private static let top = "页头"   // 不译：内部

    var body: some View {
        // 不用 Group：它把下面的出现与消失分给每个分支，进出「固定按键」也会各算一次。
        ZStack {
            if model.isShowingFixed { FixedKeysPage(groups: model.fixed) { model.isShowingFixed = false } } else { main }
        }
        .sheet(item: $model.batch) { batch in
            switch batch.kind {
            case .defaults: ShortcutBatchView(model: model, batch: batch)
            case .preset: ShortcutPresetView(model: model, batch: batch)
            }
        }
        .onAppear { model.check() }
        // 「访达右键菜单」的键在系统设置里改，回来时重读。
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in model.check() }
        .onDisappear { model.batch = nil; model.isShowingFixed = false }   // 换页时模型不停；留着的话，回到这一页面板会自己弹出来
    }

    private var main: some View {
        ScrollViewReader { proxy in
            VStack(spacing: 0) {
                header
                if model.visibleGroups.isEmpty && model.visibleFixed.isEmpty && !model.showsFinderMenu {
                    Text(tr("没有结果")).foregroundStyle(.quiet).frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView { list.padding(EdgeInsets(top: 4, leading: 24, bottom: 24, trailing: 24)).id(Self.top) }
                }
            }
            .onChange(of: model.selection) { if let id = model.selection { proxy.scrollTo(id) } }
            // 页面可能刚出现，也可能停在这一行却滚开了，两种都不会引起选中变化。
            .onChange(of: model.revealed, initial: true) {
                guard let id = model.revealed else { return }
                model.revealed = nil
                guard model.selection == id else { return proxy.scrollTo(Self.top, anchor: .top) }
                // 远处的行尚未创建，先滚到它所在的分组，再把行放在中间。
                if let group = model.visibleGroups.first(where: { $0.rows.contains { $0.id == id } }) {
                    proxy.scrollTo(group.id, anchor: .top)
                    DispatchQueue.main.async {
                        if model.selection == id { proxy.scrollTo(id, anchor: .center) }
                    }
                }
                isListFocused = true
            }
        }
        // 离开这一页时录入由它取消。
        .background { KeyCapture(recorder: model.recorder) }
    }

    private var header: some View {
        PageHeader(tr("快捷键")) {
            ShortcutSearchField(text: $model.query, focusRequests: searchRequests) {
                isListFocused = true
                // 只在从查找框过来时补选第一行。不能跟着列表的焦点补：鼠标按下也会让列表得到焦点，滚回顶部后松手就点空了。
                if model.target == nil { model.moveSelection(0) }
            }.frame(width: 190, height: 28)
            Menu {
                Group {
                    Button { model.recorder.cancel(); model.isShowingFixed = true } label: { Label(tr("固定按键"), systemImage: "keyboard") }
                    if model.canOpenMap { Button { model.openMap() } label: { Label(tr("全部快捷键"), systemImage: "command") } }
                    Divider()
                    Menu {
                        ForEach(model.groups) { group in Button(group.title + "…") { model.previewDefaults(of: group) }.disabled(group.isDefault) }
                    } label: { Label(tr("恢复一项功能的默认"), systemImage: "arrow.uturn.backward") }
                    Button { model.previewDefaults() } label: { Label(tr("全部恢复默认…"), systemImage: "arrow.uturn.backward") }
                        .disabled(model.groups.allSatisfy(\.isDefault))
                }.labelStyle(.titleAndIcon)   // 写在里面：写在 Menu 外面时 macOS 27 仍把图标藏起来
            } label: { Image(systemName: "ellipsis").font(.system(size: 14)).frame(width: 28, height: 28).contentShape(.rect) }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()   // `.borderless` 会丢掉 28×28 的外框
                .help(tr("更多")).accessibilityLabel(tr("更多"))
        }
        .background { Button(tr("查找")) { searchRequests += 1 }.keyboardShortcut("f").hidden() }
    }

    private var list: some View {
        LazyVStack(alignment: .leading, spacing: cardGroupSpacing) {
            if model.isRecovering { WarningBar(tr("恢复模式，功能都没有运行")) {} }
            if model.isDamaged {
                WarningBar(tr("快捷键设置读不出来")) { Button(tr("去处理")) { model.resetDamaged() } }.help(tr("现在从空白开始，原来的设置还留着。"))
            }
            ForEach(model.visibleGroups) { group in
                CardGroup(group.title) { ForEach(group.rows) { ShortcutRowView(model: model, row: $0, isListFocused: $isListFocused).id($0.id) } }
            }
            if model.query.isEmpty {
                if !model.orphans.isEmpty {
                    CardGroup(tr("已失效的记录")) { ForEach(model.orphans) { OrphanRow(model: model, orphan: $0) } }
                }
            } else {
                ForEach(model.visibleFixed) { FixedKeyCard(group: $0, title: tr("固定按键 · \($0.title)")) }
            }
            if model.showsFinderMenu { FinderMenuCard(key: model.finderKey) }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .contentShape(.rect)
        .focusable().focusEffectDisabled().focused($isListFocused)
        .accessibilityElement(children: .contain).accessibilityLabel(tr("快捷键"))
        // 不依赖系统的「键盘导航」设置。录入期间按键已被截走，不会到这里。
        .onKeyPress(.upArrow) { model.moveSelection(-1); return .handled }
        .onKeyPress(.downArrow) { model.moveSelection(1); return .handled }
        .onKeyPress(.return) { act(model.begin) }
        // ⌫ 实际送来的是 U+007F，而 `.delete` 只认 U+0008。
        .onKeyPress(keys: ["\u{7F}", .delete, .deleteForward]) { _ in act(model.clear) }
    }
    private func act(_ body: (ActionID) -> Void) -> KeyPress.Result {
        guard let id = model.target else { return .ignored }
        body(id)
        return .handled
    }
}

private struct ShortcutRowView: View {
    let model: ShortcutModel, row: ShortcutRow
    let isListFocused: FocusState<Bool>.Binding
    private var isSelected: Bool { model.selection == row.id }

    var body: some View {
        SettingsRow(.shortcut, row.title, symbol: row.symbol) {
            if case .paused(let reason?, let component) = row.status, model.recording != row.id {
                Text(reason).font(.system(size: 12)).foregroundStyle(.quiet).lineLimit(1)
                if let component { Button { model.openFeature(component) } label: { Text(tr("去开启")).font(.system(size: 12)) }.accessibilityLabel(tr("\(reason)，去开启")) }
            }
            ShortcutKeyField(model: model, row: row)
        }
        .background {
            if isSelected {
                SelectedRowFill(isFocused: isListFocused.wrappedValue).padding(2)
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
            KeyMessage(reason).help(tr("这个快捷键没有生效，菜单和搜索照常可用。"))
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
                .accessibilityLabel(tr("失效记录 \(orphan.id.rawValue)")).accessibilityValue(orphan.combo.spokenText)
        }
        .contentShape(.rect)
        .contextMenu { KeyCommandList(sections: menu) }
        .help(tr("这个动作已经不存在，快捷键不起作用。"))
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
                    .help(tr("返回快捷键")).accessibilityLabel(tr("返回快捷键"))
                Text(tr("固定按键")).font(.system(size: 20, weight: .semibold)).accessibilityAddTraits(.isHeader)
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
                    .accessibilityLabel(tr("\(row.title)，\(Words.list(row.combos.map(\.spokenText)))，固定，不能修改"))
            }
        }
    }
}

/// 批量修改的确认与结果。
struct ShortcutBatchView: View {
    let model: ShortcutModel, batch: ShortcutBatch
    var body: some View {
        let width = Self.nameWidth(batch.items)
        VStack(alignment: .leading, spacing: 16) {
            Text(batch.title).font(.system(size: 15, weight: .semibold)).accessibilityAddTraits(.isHeader)
            // 每行 42 加分隔线，最多露出 8 行，其余滚动。
            ScrollView { CardGroup { ForEach(batch.items) { row($0, name: width) } } }.frame(height: CGFloat(min(batch.items.count, 8)) * 43 - 1)
            HStack(spacing: 8) {
                Spacer()
                if batch.isDone {
                    Button(tr("关闭")) { model.batch = nil }.keyboardShortcut(.defaultAction)
                } else {
                    Button(tr("取消"), role: .cancel) { model.batch = nil }.keyboardShortcut(.cancelAction)
                    Button(tr("恢复 \(batch.count) 项")) { model.confirmBatch() }.keyboardShortcut(.defaultAction).disabled(batch.count == 0)
                }
            }.controlSize(.large)
        }
        .padding(20).frame(width: 500).background(.page)
    }
    private func row(_ item: ShortcutBatch.Item, name: CGFloat) -> some View {
        HStack(spacing: 10) {
            // 英文名挨着「被占用」那一句时放不下一行，折行不截断。
            Text(item.title).font(.system(size: 13)).lineLimit(2).fixedSize(horizontal: false, vertical: true).frame(width: name, alignment: .leading)
            Group { if let old = item.old { KeyCap(old.displayText) } else { Text(tr("未设置")).foregroundStyle(.quiet) } }.frame(minWidth: 72, alignment: .leading)
            Image(systemName: "chevron.right").font(.system(size: 10, weight: .medium)).foregroundStyle(.quiet).frame(width: 14)
            if let new = item.new { KeyCap(new.displayText) } else { Text(tr(key: .init("shortcut.none", defaultValue: "清除", comment: "批量改键的新值：改完就没有快捷键了，不是按钮"))).foregroundStyle(.quiet) }
            Spacer(minLength: 0)
            if let failure = item.failure { KeyMessage(Self.taken(item)).help(failure) }
        }
        .font(.system(size: 12)).padding(.horizontal, 14).frame(minHeight: 42)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken(item))
    }
    /// 名称一列有多宽：照这一批最长的，各行后面几列才对得齐。最少 96；后面几样放不下时让出来，名称折行。
    static func nameWidth(_ items: [ShortcutBatch.Item]) -> CGFloat {
        func width(_ text: String, _ size: CGFloat, _ weight: NSFont.Weight = .regular) -> CGFloat { textWidth(text, .systemFont(ofSize: size, weight: weight)) }
        func cap(_ combo: KeyCombo?) -> CGFloat { combo.map { width($0.displayText, 12) + CGFloat($0.displayText.count) + 16 } ?? 0 }
        // 432 是一行里能放东西的宽，54 是箭头与各样之间的空，图标与它后面的空占 20。
        let rest = items.map { item in
            max(cap(item.old), 72) + max(cap(item.new), 40) + (item.failure == nil ? 0 : width(Self.taken(item), 12, .medium) + 20 + 10)
        }.max() ?? 0
        return max(96, min(items.map { width($0.title, 13) }.max() ?? 0, 432 - 54 - rest))
    }
    private static func taken(_ item: ShortcutBatch.Item) -> String { item.old == nil ? tr("被占用") : tr("被占用，保留原键") }
    /// 一种情形一整句：「未设置」「清除」拼进别的句子里译不通。
    private func spoken(_ item: ShortcutBatch.Item) -> String {
        let change = if let new = item.new?.spokenText {
            item.old.map { tr("\(item.title)，从 \($0.spokenText) 改为 \(new)") } ?? tr("\(item.title)，从 未设置 改为 \(new)")
        } else { tr("\(item.title)，从 \(item.old?.spokenText ?? tr("未设置")) 改为 清除") }
        return item.failure.map { tr("\(change)，改不了：\($0)") } ?? change
    }
}

/// 一次应用一个功能的全部建议键：用不了的列在上面并写明结果，其余列在下面。
struct ShortcutPresetView: View {
    let model: ShortcutModel, batch: ShortcutBatch
    var body: some View {
        let taken = batch.items.filter { $0.failure != nil }, usable = batch.items.filter { $0.failure == nil }
        VStack(alignment: .leading, spacing: 16) {
            Text(batch.title).font(.system(size: 15, weight: .semibold)).frame(height: 22).accessibilityAddTraits(.isHeader)
            if !taken.isEmpty {
                section("exclamationmark.triangle", .warning, tr("\(taken.count) 个被占用")) {
                    // 每行 40 加分隔线，最多露出 6 行，其余滚动。
                    ScrollView { CardGroup { ForEach(taken, content: row) } }.frame(height: CGFloat(min(taken.count, 6)) * 41 - 1)
                }
            }
            if !usable.isEmpty {
                section("checkmark", .success, batch.isDone ? tr("\(usable.count) 个已应用") : tr("\(usable.count) 个可用")) {
                    CardGroup {
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 22), count: 3), spacing: 0) { ForEach(usable, content: cell) }
                            .padding(.horizontal, 14).padding(.vertical, 6)
                    }
                }
            }
            HStack(spacing: 8) {
                Spacer()
                if batch.isDone {
                    Button(tr("关闭")) { model.batch = nil }.keyboardShortcut(.defaultAction)
                } else {
                    Button(tr("取消"), role: .cancel) { model.batch = nil }.keyboardShortcut(.cancelAction)
                    Button(tr("应用 \(batch.count) 个")) { model.confirmBatch() }.keyboardShortcut(.defaultAction).disabled(!batch.hasWork)
                }
            }.controlSize(.large)
        }
        .padding(22).frame(width: 600).background(.page)
    }
    private func section(_ symbol: String, _ color: Color, _ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: symbol).font(.system(size: 13, weight: .medium)).foregroundStyle(color).frame(width: 16).accessibilityHidden(true)
                Text(title).font(.system(size: 12, weight: .medium)).foregroundStyle(.quiet).accessibilityAddTraits(.isHeader)
            }.frame(height: 17).padding(.horizontal, 2)
            content()
        }
    }
    private func row(_ item: ShortcutBatch.Item) -> some View {
        HStack(spacing: 10) {
            Image(systemName: item.symbol).font(.system(size: 15)).foregroundStyle(.quiet).frame(width: 30)
            Text(item.title).font(.system(size: 13)).lineLimit(2)
            if let new = item.new { KeyCap(new.displayText) }
            Text(item.failure ?? "").font(.system(size: 12, weight: .medium)).foregroundStyle(.warning).lineLimit(2)
            Spacer(minLength: 0)
            if let old = item.old {
                HStack(spacing: 6) { Text(tr("保持")).font(.system(size: 12)).foregroundStyle(.quiet); KeyCap(old.displayText) }.fixedSize()
            } else { Text(tr("留空")).font(.system(size: 12)).foregroundStyle(.quiet) }
        }
        .padding(.horizontal, 14).frame(minHeight: 40)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(item.old.map { tr("\(item.title)，\(item.new?.spokenText ?? "")，\(item.failure ?? "")，保持 \($0.spokenText)") }
            ?? tr("\(item.title)，\(item.new?.spokenText ?? "")，\(item.failure ?? "")，留空"))
    }
    private func cell(_ item: ShortcutBatch.Item) -> some View {
        let replaced = item.old == item.new ? nil : item.old
        return HStack(spacing: 8) {
            Image(systemName: item.symbol).font(.system(size: 12)).foregroundStyle(.quiet).frame(width: 24)
            // 一列只留得下六个汉字上下，英文名长的折成两行。
            Text(item.title).lineLimit(2).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
            Text(item.new?.displayText ?? "").tracking(1).foregroundStyle(.quiet).lineLimit(1).fixedSize()
        }
        .font(.system(size: 12)).frame(minHeight: 28).contentShape(.rect)
        .help(replaced.map { tr("替换现在的 \($0.displayText)") } ?? "")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(replaced.map { tr("\(item.title)，\(item.new?.spokenText ?? "")，替换现在的 \($0.spokenText)") } ?? tr("\(item.title)，\(item.new?.spokenText ?? "")"))
    }
}
