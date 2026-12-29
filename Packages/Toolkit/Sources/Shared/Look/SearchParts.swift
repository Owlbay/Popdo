import SwiftUI
import Words

// 输入一行字、下面列结果的面板（搜索、剪贴板历史）共用的外观。只管样子与点按；选中谁、面板多高、按键怎么走归各自的面板。

/// 输入行里的标签。给了 `remove` 是一个条件，带叉，点叉去掉；不给就是固定的范围名，如「剪贴板历史」。
public struct ConditionTag: View {
    private let title: String, symbol: String, remove: (() -> Void)?
    /// - Parameter symbol: 空字符串即没有图标。
    public init(_ title: String, symbol: String = "", remove: (() -> Void)? = nil) { self.title = title; self.symbol = symbol; self.remove = remove }

    public var body: some View {
        HStack(spacing: 6) {
            if !symbol.isEmpty { Image(systemName: symbol).font(.system(size: 13)).frame(width: 16).accessibilityHidden(true) }
            Text(title).font(.system(size: 13, weight: remove == nil ? .medium : .regular)).lineLimit(1).truncationMode(.middle)
            if let remove {
                Button(action: remove) { Image(systemName: "xmark").font(.system(size: 9, weight: .medium)).frame(width: 15, height: 26).contentShape(Rectangle()) }
                    .buttonStyle(.plain).foregroundStyle(.quiet).help(tr("去掉「\(title)」")).accessibilityLabel(tr("去掉「\(title)」"))
            }
        }
        .padding(.leading, remove == nil ? 9 : 10).padding(.trailing, remove == nil ? 11 : 6)
        .frame(height: remove == nil ? 28 : 26)
        .background(.control, in: .rect(cornerRadius: 7))
        .accessibilityElement(children: .contain)
    }
}
/// 输入行里的路径，与标签同款。前面几段能点，点了回到那一层；末段是现在所在的。放不下时中间收成「…」，首尾留着；窄得连首尾都认不出时只写现在所在的。
public struct PathTag: View {
    private let titles: [String], symbol: String, go: (Int) -> Void, leave: () -> Void
    /// - Parameter titles: 从最外层到现在这一层。
    public init(_ titles: [String], symbol: String, go: @escaping (Int) -> Void, leave: @escaping () -> Void) { self.titles = titles; self.symbol = symbol; self.go = go; self.leave = leave }

    /// 从全写到只剩首尾；nil 是收起的几层。
    private var choices: [[Int?]] { [Array(titles.indices)] + (2..<max(2, titles.count)).map { [0, nil] + Array($0..<titles.count) } }
    public var body: some View {
        ViewThatFits(in: .horizontal) {
            ForEach(choices, id: \.self) { choice in line(choice) }
            if titles.count > 1 {
                line(choices.last!).frame(idealWidth: 160)   // 再窄就只剩一串「…」
                line([titles.count - 1])
            }
        }
            .frame(height: 26).accessibilityElement(children: .contain).accessibilityLabel(tr("所在文件夹"))
    }
    private func line(_ choice: [Int?]) -> some View {
        HStack(spacing: 6) {
            Image(systemName: symbol).font(.system(size: 13)).frame(width: 16).accessibilityHidden(true)
            ForEach(Array(choice.enumerated()), id: \.offset) { offset, index in
                if offset > 0 { Image(systemName: "chevron.right").font(.system(size: 8, weight: .medium)).frame(width: 10).foregroundStyle(.tertiary).accessibilityHidden(true) }
                if let index, index < titles.count - 1 {
                    // 都放不下时先截末段，最外层是哪里要看得见。
                    Button { go(index) } label: { Text(titles[index]).truncationMode(.middle).frame(height: 26).contentShape(Rectangle()) }
                        .buttonStyle(.plain).foregroundStyle(.quiet).layoutPriority(1).help(tr("回到「\(titles[index])」")).accessibilityLabel(tr("回到「\(titles[index])」"))
                } else { Text(index.map { titles[$0] } ?? "…").truncationMode(.middle).layoutPriority(index == nil ? 1 : 0) }
            }
            Button(action: leave) { Image(systemName: "xmark").font(.system(size: 9, weight: .medium)).frame(width: 15, height: 26).contentShape(Rectangle()) }
                .buttonStyle(.plain).foregroundStyle(.quiet).help(tr("回到进入前的搜索")).accessibilityLabel(tr("回到进入前的搜索"))
        }
        .font(.system(size: 13)).lineLimit(1).padding(.leading, 10).padding(.trailing, 6).frame(height: 26)
        .background(.control, in: .rect(cornerRadius: 7))
    }
}
/// 输入行右侧的开关，如「正文」。开着实心带勾，关着描边。
public struct ToggleTag: View {
    private let title: String, isOn: Bool, toggle: () -> Void
    public init(_ title: String, isOn: Bool, toggle: @escaping () -> Void) { self.title = title; self.isOn = isOn; self.toggle = toggle }

    public var body: some View {
        Button(action: toggle) {
            HStack(spacing: 6) {
                if isOn { Image(systemName: "checkmark").font(.system(size: 10, weight: .semibold)) }
                Text(title).font(.system(size: 12, weight: .medium))
            }
            .foregroundStyle(isOn ? AnyShapeStyle(Color(nsColor: .alternateSelectedControlTextColor)) : AnyShapeStyle(.quiet))
            .padding(.horizontal, 10).frame(height: 26).fixedSize()
            .background(isOn ? Color(nsColor: .selectedContentBackgroundColor) : .clear, in: .rect(cornerRadius: 7))
            .overlay { if !isOn { RoundedRectangle(cornerRadius: 7).strokeBorder(Color.controlStrong) } }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityLabel(title).accessibilityAddTraits(isOn ? [.isToggle, .isSelected] : .isToggle)
    }
}
/// 输入行左侧的模式，选中的垫灰底，右边一道竖线隔开打字的地方。给的宽度放不下全部时只留选中的那一个，点它弹出全部。
public struct CategoryTabs<ID: Hashable>: View {
    private let items: [(id: ID, title: String)], selection: ID, help: String, select: (ID) -> Void
    /// - Parameter help: 停在哪一个上都写这句，如换模式的按键。
    public init(_ items: [(id: ID, title: String)], selection: ID, help: String = "", select: @escaping (ID) -> Void) { self.items = items; self.selection = selection; self.help = help; self.select = select }

    public var body: some View {
        ViewThatFits(in: .horizontal) {
            divided {
                HStack(spacing: 2) {
                    ForEach(items, id: \.id) { item in
                        let isSelected = item.id == selection
                        Button { select(item.id) } label: { tab(item.title, isSelected: isSelected) }
                            .buttonStyle(.plain).help(help).accessibilityAddTraits(isSelected ? .isSelected : [])
                    }
                }
                .accessibilityElement(children: .contain).accessibilityLabel(tr("模式"))
            }
            divided { menu }
        }
    }
    private var menu: some View {
        let title = items.first { $0.id == selection }?.title ?? ""
        return Menu {
            Picker(tr("模式"), selection: Binding(get: { selection }, set: { select($0) })) {
                ForEach(items, id: \.id) { Text($0.title).tag($0.id) }
            }.pickerStyle(.inline).labelsHidden()
        } label: { tab(title, isSelected: true, opens: true) }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().help(help)
        .accessibilityLabel(tr("模式")).accessibilityValue(title)
    }
    private func tab(_ title: String, isSelected: Bool, opens: Bool = false) -> some View {
        HStack(spacing: 4) {
            Text(title).font(.system(size: 13, weight: isSelected ? .medium : .regular))
            if opens { Image(systemName: "chevron.down").font(.system(size: 8, weight: .semibold)).accessibilityHidden(true) }
        }
        .foregroundStyle(isSelected ? AnyShapeStyle(.primary) : AnyShapeStyle(.quiet)).lineLimit(1).fixedSize()
        .padding(.horizontal, 10).frame(height: 24).background(isSelected ? Color.controlStrong : .clear, in: .rect(cornerRadius: 6)).contentShape(Rectangle())
    }
    private func divided(@ViewBuilder _ content: () -> some View) -> some View {
        HStack(spacing: 10) { content(); Divider().frame(height: 20).accessibilityHidden(true) }.fixedSize()
    }
}
/// 列表里一组的名称。
public struct GroupTitle: View {
    public static let height: CGFloat = 28
    private let title: String
    public init(_ title: String) { self.title = title }

    public var body: some View {
        Text(title).font(.system(size: 12, weight: .medium)).foregroundStyle(.quiet).padding(.top, 4)
            .padding(.horizontal, 12).frame(maxWidth: .infinity, alignment: .leading).frame(height: Self.height).accessibilityAddTraits(.isHeader)
    }
}

/// 一行结果，也用来画动作层里的一行。选中时整行用系统的选中色；里面的次要文字、图标要加 `rowDetail()` 才跟着变。
/// 单击选中，双击执行。旁白怎么念由使用方加。
public struct ResultRow<Content: View>: View {
    private let isSelected: Bool, isDimmed: Bool, height: CGFloat, leading: CGFloat, trailing: CGFloat, spacing: CGFloat, radius: CGFloat
    private let select: () -> Void, run: () -> Void, content: Content
    /// - Parameter isDimmed: 没选中时整行用次要色，如没有开启的功能。
    public init(isSelected: Bool, isDimmed: Bool = false, height: CGFloat = 44, leading: CGFloat = 12, trailing: CGFloat = 12, spacing: CGFloat = 12, radius: CGFloat = 9,
                select: @escaping () -> Void, run: @escaping () -> Void, @ViewBuilder content: () -> Content) {
        self.isSelected = isSelected; self.isDimmed = isDimmed; self.height = height; self.leading = leading; self.trailing = trailing
        self.spacing = spacing; self.radius = radius; self.select = select; self.run = run; self.content = content()
    }

    public var body: some View {
        HStack(spacing: spacing) { content }
            .foregroundStyle(isSelected ? AnyShapeStyle(Color(nsColor: .alternateSelectedControlTextColor)) : isDimmed ? AnyShapeStyle(.quiet) : AnyShapeStyle(.primary))
            .padding(.leading, leading).padding(.trailing, trailing).frame(maxWidth: .infinity, alignment: .leading).frame(height: height)
            .background(isSelected ? Color(nsColor: .selectedContentBackgroundColor) : .clear, in: .rect(cornerRadius: radius)).contentShape(Rectangle())
            .simultaneousGesture(TapGesture(count: 2).onEnded(run)).simultaneousGesture(TapGesture().onEnded(select))
            .environment(\.isInSelectedRow, isSelected)
    }
}
extension EnvironmentValues { @Entry var isInSelectedRow = false }
extension View {
    /// `ResultRow` 里的次要内容：平时次要色，所在行选中时用选中文字色。
    public func rowDetail() -> some View { modifier(RowDetail()) }
}
private struct RowDetail: ViewModifier {
    @Environment(\.isInSelectedRow) private var isSelected
    func body(content: Content) -> some View {
        content.foregroundStyle(isSelected ? AnyShapeStyle(Color(nsColor: .alternateSelectedControlTextColor)) : AnyShapeStyle(.quiet))
    }
}
/// 行尾的描边小标签，如「正文」、应用的别名。
public struct RowTag: View {
    private let text: String
    @Environment(\.isInSelectedRow) private var isSelected
    public init(_ text: String) { self.text = text }

    public var body: some View {
        Text(text).font(.system(size: 12)).lineLimit(1).rowDetail().padding(.horizontal, 7).frame(height: 20).fixedSize()
            .overlay { RoundedRectangle(cornerRadius: 5).strokeBorder(isSelected ? Color(nsColor: .alternateSelectedControlTextColor).opacity(0.7) : Color.controlStrong) }
    }
}

/// 底栏右侧的一项：键帽加它做什么。
public struct KeyHint {
    public var key: String, title: String, run: (() -> Void)?
    /// - Parameter run: 给了就能点。
    public init(_ key: String, _ title: String, run: (() -> Void)? = nil) { self.key = key; self.title = title; self.run = run }
}
/// 面板底栏：左侧一句状态，后面可带一个按钮；右侧几个按键提示。都空时使用方不画它。
public struct PanelFooter: View {
    public static let height: CGFloat = 38
    /// 状态后面的按钮，如「撤销」。
    public struct Button {
        public var title: String, isAccent: Bool, run: () -> Void
        /// - Parameter isAccent: 用强调色写，请用户留意；否则是普通文字色。
        public init(_ title: String, isAccent: Bool = false, run: @escaping () -> Void) { self.title = title; self.isAccent = isAccent; self.run = run }
    }
    private let status: String?, button: Button?, hints: [KeyHint]
    public init(status: String? = nil, button: Button? = nil, hints: [KeyHint]) { self.status = status; self.button = button; self.hints = hints }

    public var body: some View {
        HStack(spacing: 24) {
            HStack(spacing: 8) {
                if let status { Text(status).lineLimit(1) }
                if let button {
                    SwiftUI.Button(action: button.run) { Text(button.title).fontWeight(.medium).padding(.horizontal, 4).frame(height: 24).contentShape(Rectangle()) }
                        .buttonStyle(.plain).foregroundStyle(button.isAccent ? Color.accentColor : .primary).fixedSize()
                }
            }
            Spacer(minLength: 0)
            ForEach(Array(hints.enumerated()), id: \.offset) { _, hint in
                if let run = hint.run { SwiftUI.Button(action: run) { label(hint).contentShape(Rectangle()) }.buttonStyle(.plain).accessibilityLabel(hint.title) } else { label(hint).accessibilityElement(children: .combine) }
            }
        }
        .font(.system(size: 12)).foregroundStyle(.quiet).padding(.horizontal, 16).frame(height: Self.height)
        .overlay(alignment: .top) { Divider() }
    }
    private func label(_ hint: KeyHint) -> some View { HStack(spacing: 8) { KeyCap(hint.key).foregroundStyle(Color.primary); Text(hint.title) }.fixedSize() }
}

/// 列表右侧的预览栏：上面是内容，下面一行行「名称　值」。左边自带分隔线，宽度由使用方定。
public struct PreviewPane<Content: View>: View {
    private let facts: [(label: String, value: String)], isFilling: Bool, padding: CGFloat, spacing: CGFloat, content: Content
    /// - Parameter isFilling: 内容占满余下的高度，明细沉到底（正文）；否则明细紧跟在内容下面（缩略图）。
    public init(facts: [(label: String, value: String)], isFilling: Bool = false, padding: CGFloat = 20, spacing: CGFloat = 20, @ViewBuilder content: () -> Content) {
        self.facts = facts; self.isFilling = isFilling; self.padding = padding; self.spacing = spacing; self.content = content()
    }

    public var body: some View {
        VStack(spacing: spacing) {
            if isFilling { content.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading) } else { content }
            if !facts.isEmpty {
                VStack(spacing: 7) {
                    ForEach(Array(facts.enumerated()), id: \.offset) { _, fact in
                        HStack(spacing: 12) {
                            Text(fact.label).foregroundStyle(.quiet).fixedSize()
                            Spacer(minLength: 0)
                            Text(fact.value).lineLimit(1).truncationMode(.middle)
                        }.accessibilityElement(children: .combine)
                    }
                }.font(.system(size: 12))
            }
        }
        .padding(padding).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .overlay(alignment: .leading) { HStack(spacing: 0) { Divider() } }   // 在 HStack 里才是竖线
    }
}
