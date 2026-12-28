import AppWords
import struct Contracts.ComponentID
import struct Contracts.SearchNames   // 整个导入的话，下面的 Content 会与契约里的同名
import Look
import SwiftUI

extension SearchModes {
    /// 「搜索」功能页最上面的一组。偏好是宿主的，上下文用不到。
    /// - Parameter isOn: 组件开没开，用来在行上写「未开启」。
    func section(isOn: @escaping @MainActor (ComponentID) -> Bool) -> SettingsSection {
        let other = synonyms("模式、类别、Tab、search mode")
        var section = SettingsSection(component: "search.files", slot: .page(order: 5)) { _ in AnyView(SearchModesSection(modes: self, isOn: isOn).searchMark(SearchModesSection.mark)) }
        section.find = .init(title: SearchModesSection.title, aliases: other.words, searchNames: SearchNames(name("搜索模式"), other), mark: SearchModesSection.mark)
        return section
    }
}

/// 面板用哪几个模式、什么次序（规格 search-modes 第 6 节）。改了马上存，面板下次打开生效。
struct SearchModesSection: View {
    static let title = tr("搜索模式")
    static let mark = AnyHashable(Mark.modes)
    private enum Mark: Hashable { case modes }

    let modes: SearchModes, isOn: @MainActor (ComponentID) -> Bool
    @State private var selection: AnyHashable?
    @State private var drag: RowDrag<SearchMode>?

    var body: some View {
        KeyboardRows(name: Self.title, ids: modes.choice.modes.map { AnyHashable($0) }, selection: $selection, act: act) { cursor in
            CardGroup(Self.title) {
                VStack(spacing: 0) {
                    ForEach(Array(rows.enumerated()), id: \.element) { index, mode in
                        if index > 0 { Divider().padding(.horizontal, 14) }
                        row(mode, cursor)
                    }
                }
            }
        }
    }
    private var rows: [SearchMode] { RowDrag.arranged(modes.choice.modes, by: \.self, while: drag) }

    private func row(_ mode: SearchMode, _ cursor: RowCursor) -> some View {
        let isAvailable = isAvailable(mode), isEnabled = modes.choice.enabled.contains(mode)
        return HStack(spacing: 10) {
            DragHandle(id: mode, ids: modes.choice.modes, drag: $drag, move: move)
            Text(mode.title).font(.system(size: 13)).foregroundStyle(isAvailable ? AnyShapeStyle(.primary) : AnyShapeStyle(.quiet)).lineLimit(1)
            if mode == .files, !modes.choice.enabled.contains(.folders) { note(tr("含文件夹")) }
            Spacer(minLength: 0)
            if !isAvailable { note(tr("未开启")) } else if mode == first { note(tr("打开时先看它")) }
            Toggle(tr("开启\(mode.title)"), isOn: Binding(get: { modes.choice.enabled.contains(mode) }, set: { turn(mode, $0) }))
                .labelsHidden().toggleStyle(.switch).controlSize(.small)
                .disabled(isEnabled && modes.choice.enabled.count == 1)   // 最后一个关不掉
        }
        .padding(.horizontal, 14).frame(height: reorderRowHeight)
        .row(mode, cursor)
        .reorderable(mode, drag: drag, title: mode.title) { nudge(mode, $0) }
    }
    private func note(_ text: String) -> some View { Text(text).font(.system(size: 12)).foregroundStyle(.quiet).lineLimit(1) }

    /// 来源开着没有。命令与「全部」是宿主自己的，一直在。
    private func isAvailable(_ mode: SearchMode) -> Bool {
        switch mode {
        case .apps: isOn("search.apps")
        case .files, .folders: isOn("search.files")
        case .commands, .all: true
        }
    }
    /// 打开面板停在的那一个，与面板的算法一致：开着的里第一个能用的，一个也没有就是「全部」。
    private var first: SearchMode { modes.choice.listed.first(where: isAvailable) ?? .all }

    // MARK: 改

    private func turn(_ mode: SearchMode, _ on: Bool) { modes.change { $0.turn(mode, on: on) } }
    private func move(_ mode: SearchMode, to index: Int) {
        var new = modes.choice.modes
        guard let old = new.firstIndex(of: mode), old != index, new.indices.contains(index) else { return }
        new.insert(new.remove(at: old), at: index)
        modes.change { $0.arrange(new) }
    }
    private func nudge(_ mode: SearchMode, _ offset: Int) { RowDrag.nudge(mode, by: offset, in: modes.choice.modes, move: move) }
    /// ⌥↑ ⌥↓ 移动，空格开关。
    private func act(_ press: KeyPress, _ row: AnyHashable) -> Bool {
        guard let mode = row.base as? SearchMode else { return false }
        switch press.key {
        case .upArrow: nudge(mode, -1)
        case .downArrow: nudge(mode, 1)
        case .space where !modes.choice.enabled.contains(mode) || modes.choice.enabled.count > 1: turn(mode, !modes.choice.enabled.contains(mode))
        default: return false
        }
        return true
    }
}
