import Contracts
import Look
import SwiftUI
import Words

/// 「布局」：每个动作的示意图与键帽，下面是循环与间距。
struct LayoutTab: View {
    let model: LayoutSettingsModel
    /// 格子里的名称。测试换成别的语言来量。
    var title: (LayoutAction) -> String = { $0.title() }
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var gridWidth: CGFloat = 0
    /// 有过三角的格子，和那时键的状况。正在录入或没录成时不报冲突，键却没有变：照样留着三角的宽，免得一点录入整张网格就重排。
    @State private var marked: [LayoutAction: LayoutSettingsModel.KeyState] = [:]
    @Environment(\.revealAnchor) private var anchor

    var body: some View {
        VStack(spacing: cardGroupSpacing) {
            CardGroup {
                VStack(spacing: 0) {
                    HStack(spacing: 10) {
                        Text(tr("快捷键")).font(.system(size: 13, weight: .medium)).accessibilityAddTraits(.isHeader)
                        Spacer(minLength: 0)
                        Button(tr("应用预设…")) { model.context.reveal.reveal(.keyPreset(model.context.component)) }
                            .controlSize(.large).accessibilityIdentifier("windows.preset")
                        Toggle(tr("窗口快捷键"), isOn: Binding { model.isKeysOn } set: { model.setKeysOn($0) })
                            .toggleStyle(.switch).controlSize(.small).labelsHidden().accessibilityIdentifier("windows.keys")
                    }.padding(.horizontal, 14).frame(minHeight: 44)
                    let conflicts = conflicts
                    let fit = Self.fitting(LayoutAction.allCases.map { (title($0), conflicts[$0] != nil || model.isKeysOn && marked[$0] == model.keyState(of: $0) ? ActionCell.markWidth : 0) },
                                           caps: model.isKeysOn ? LayoutAction.allCases.compactMap { model.combo(of: $0)?.displayText } : [], in: gridWidth)
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 2), count: fit.columns), spacing: 8) {
                        ForEach(LayoutAction.allCases, id: \.self) { ActionCell(model: model, action: $0, name: title($0), gridWidth: gridWidth, lines: fit.lines) }
                    }
                    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { gridWidth = $0 }
                    .onChange(of: conflicts, initial: true) { marked.merge(conflicts) { $1 } }
                    .coordinateSpace(.named(ActionCell.grid))
                    .padding(EdgeInsets(top: 4, leading: 8, bottom: 12, trailing: 8))
                }
                if model.isKeysOn { SettingsRow(.item, tr("布局面板")) { ShortcutCap(action: LayoutComponent.panel.rawValue) }.placed(LayoutComponent.panel, anchor) }
            }
            CardGroup {
                SettingsRow(.item, tr("平滑移动窗口")) {
                    Toggle(tr("平滑移动窗口"), isOn: Binding { !reduceMotion && model.settings.smoothMovement } set: { isOn in model.update { $0.smoothMovement = isOn } })
                        .toggleStyle(.switch).controlSize(.small).labelsHidden().disabled(reduceMotion).accessibilityIdentifier("windows.smooth")
                }
                SettingsRow(.item, tr("连按切换大小")) {
                    Toggle(tr("连按切换大小"), isOn: Binding { model.settings.cycleSizes } set: { isOn in model.update { $0.cycleSizes = isOn } })
                        .toggleStyle(.switch).controlSize(.small).labelsHidden().accessibilityIdentifier("windows.cycle")
                } detail: {
                    HStack(spacing: 5) {
                        ForEach([LayoutAction.leftHalf, .firstTwoThirds, .firstThird], id: \.self) { ZoneGlyph(action: $0, size: CGSize(width: 30, height: 20)) }
                    }
                }
                ForEach(LayoutSettingsModel.Spacing.allCases, id: \.self) { SpacingRow(model: model, spacing: $0) }
            }
        }
    }

    private var conflicts: [LayoutAction: LayoutSettingsModel.KeyState] {
        guard model.isKeysOn else { return [:] }
        return Dictionary(uniqueKeysWithValues: LayoutAction.allCases.filter { model.conflict(of: $0) != nil }.map { ($0, model.keyState(of: $0)) })
    }

    /// 现有最长的中文名（五个字）也就这么宽。不超过它又没有空格的名称不折行。
    private static let unsplit: CGFloat = 64
    /// 一行几格、名称几行。最多 7 格；能折的名称先折成两行，名称还放不下、或键帽比格子宽就减列。`extra` 是名称旁三角占的宽。
    static func fitting(_ names: [(title: String, extra: CGFloat)], caps: [String] = [], in width: CGFloat) -> (columns: Int, lines: Int) {
        guard width > 0 else { return (7, 1) }
        func measure(_ text: some StringProtocol) -> CGFloat { ceil((String(text) as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 12)]).width) }
        /// 整行的宽，和折成两行后较宽那一行的宽，不能折的两样相同。没有空格的长串（拉长版）从中间断。
        let sizes = names.map { name -> (full: CGFloat, folded: CGFloat) in
            let full = measure(name.title), words = name.title.split(separator: " ")
            let folded = words.count > 1 ? (1..<words.count).map { max(measure(words[..<$0].joined(separator: " ")), measure(words[$0...].joined(separator: " "))) }.min()!
                : full > unsplit ? measure(name.title.prefix((name.title.count + 1) / 2)) : full
            return (full + name.extra, folded + name.extra)
        }
        func cell(_ columns: Int) -> CGFloat { (width - 2 * CGFloat(columns - 1)) / CGFloat(columns) }
        // `KeyCap`：12 号字，每个字后面多 1，两边各 8。
        let cap = caps.map { measure($0) + CGFloat($0.count) + 16 }.max() ?? 0
        let columns = (2...7).reversed().first { count in cap <= cell(count) && sizes.allSatisfy { $0.folded <= cell(count) } } ?? 1
        return (columns, sizes.contains { $0.full > cell(columns) } ? 2 : 1)
    }
}

/// 网格里的一格：分区图、名称、键帽。录入框和没录成的原因比格子宽，用完就收：盖在旁边的键帽上面，不出卡片，也不把这一行撑开。
/// 键没生效会一直留着，不能盖住旁边：键帽照原样，名称前加三角，原因在悬停提示和旁白里。
private struct ActionCell: View {
    static let grid = "windows.grid"
    static let markWidth: CGFloat = 17
    let model: LayoutSettingsModel, action: LayoutAction, name: String, gridWidth: CGFloat, lines: Int
    @State private var cell = CGRect.zero
    @State private var capWidth: CGFloat = 0
    @Environment(\.revealAnchor) private var anchor
    private var conflict: KeyConflict? { model.isKeysOn ? model.conflict(of: action) : nil }
    private var isWide: Bool { model.isKeysOn && conflict == nil && capWidth > cell.width }

    var body: some View {
        VStack(spacing: 6) {
            ZoneGlyph(action: action).foregroundStyle(.quiet)
            HStack(alignment: lines == 1 ? .center : .firstTextBaseline, spacing: 3) {
                if conflict != nil { Image(systemName: "exclamationmark.triangle").font(.system(size: 11, weight: .medium)).foregroundStyle(.warning).accessibilityHidden(true) }
                if lines == 1 {
                    Text(name).font(.system(size: 12)).lineLimit(1).fixedSize()
                } else {
                    Text(name).font(.system(size: 12)).multilineTextAlignment(.center).lineLimit(lines, reservesSpace: true).fixedSize(horizontal: false, vertical: true)
                }
            }
            if model.isKeysOn {
                Color.clear.frame(height: 22).overlay {
                    if let conflict {
                        // 原因排在键的左边：照键帽的大小裁掉它，点击也只认这一块。
                        KeyCap(conflict.combo.displayText).hidden()
                            .overlay(alignment: .trailing) { ShortcutCap(action: action.id.rawValue).fixedSize() }
                            .clipped().contentShape(.rect)
                    } else {
                        ShortcutCap(action: action.id.rawValue).fixedSize()
                            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { capWidth = $0 }
                            .background { if isWide { Color.card.padding(.horizontal, -6) } }
                            .offset(x: shift)
                    }
                }
            }
        }
        .help(conflict.map { tr("快捷键没有生效：\($0.reason)。菜单和搜索照常可用。") } ?? "")
        .padding(.vertical, 6).frame(maxWidth: .infinity).placed(action.id, anchor)
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Self.grid)) } action: { cell = $0 }
        .zIndex(isWide ? 1 : 0)
    }
    /// 靠边的格子往里挪，露出整个录入框。
    private var shift: CGFloat {
        guard isWide else { return 0 }
        let start = min(max(cell.midX - capWidth / 2, 0), max(gridWidth - capWidth, 0))
        return start + capWidth / 2 - cell.midX
    }
}

/// 一行间距：减、数值、加。数值可以直接填；放不下时标红并说明上限，不保存。
private struct SpacingRow: View {
    let model: LayoutSettingsModel, spacing: LayoutSettingsModel.Spacing
    /// 正在填的内容；nil 时显示存着的值。
    @State private var draft: String?
    @State private var most: Int?
    @FocusState private var isEditing: Bool

    var body: some View {
        SettingsRow(.item, spacing.title) {
            HStack(spacing: 10) {
                if let most { Text(tr("最多 \(most) 点")).font(.system(size: 12, weight: .medium)).foregroundStyle(.failure).accessibilityIdentifier("windows.\(spacing).limit") }
                HStack(spacing: 0) {
                    step("minus", spacing.decrease, by: -1)
                    HStack(spacing: 3) {
                        TextField(spacing.title, text: Binding { draft ?? "\(value)" } set: { type($0.filter { "0"..."9" ~= $0 }) })
                            .textFieldStyle(.plain).labelsHidden().multilineTextAlignment(.trailing).focused($isEditing).fixedSize()
                            .onSubmit { commit() }.accessibilityIdentifier("windows.\(spacing).value")
                        Text(tr("点")).accessibilityHidden(true)
                    }.font(.system(size: 13).monospacedDigit()).frame(minWidth: 44)
                    step("plus", spacing.increase, by: 1)
                }
                .background(.control, in: .rect(cornerRadius: 7))
                .overlay { if most != nil { RoundedRectangle(cornerRadius: 8).stroke(.failure, lineWidth: 2).padding(-1) } }
            }
        }
        // 没存成的留着红框与原因，不悄悄跳回原值。
        .onChange(of: isEditing) { if !isEditing { commit() } }
    }
    private var value: Int { model.value(of: spacing) }
    private func type(_ text: String) {
        guard text != draft ?? "\(value)" else { return }   // 离开输入框时系统会原样再写一遍，那不是又改了
        draft = text; most = nil
    }
    private func commit() {
        guard let text = draft else { return }
        guard !text.isEmpty else { draft = nil; return }
        most = model.set(spacing, to: Int(text) ?? .max)   // 位数多到装不下的也是超限
        if most == nil { draft = nil }
    }
    private func step(_ symbol: String, _ name: String, by delta: Int) -> some View {
        Button {
            draft = nil
            most = model.set(spacing, to: max(0, value + delta))
        } label: { Image(systemName: symbol).font(.system(size: 11)).frame(width: 26, height: 24).contentShape(.rect) }
            .buttonStyle(.plain).buttonRepeatBehavior(.enabled).help(name).accessibilityLabel(name).accessibilityIdentifier("windows.\(spacing).\(symbol)")
    }
}
