import SwiftUI
import Words

/// 页面里的警告条：一句话加右侧的按钮，按钮的大小由这里定。
public struct WarningBar<Actions: View>: View {
    private let text: String, actions: Actions
    public init(_ text: String, @ViewBuilder actions: () -> Actions) { self.text = text; self.actions = actions() }

    public var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle").font(.system(size: 14)).frame(width: 18).foregroundStyle(.warning).accessibilityHidden(true)
            Text(text).font(.system(size: 13, weight: .medium))
            Spacer(minLength: 0)
            actions.controlSize(.large)
        }
        .padding(EdgeInsets(top: 6, leading: 14, bottom: 6, trailing: 8))
        .frame(minHeight: 48)
        .background(.warningFill, in: .rect(cornerRadius: 10))
    }
}

/// 键帽。只管样子，点了做什么、旁白怎么念由使用方加。
public struct KeyCap: View {
    private let text: String
    public init(_ text: String) { self.text = text }

    public var body: some View {
        Text(text).font(.system(size: 12)).tracking(1).lineLimit(1).fixedSize()
            .padding(.horizontal, 8)
            .frame(height: 22)
            .background(.control, in: .rect(cornerRadius: 6))
            .outline(6, usual: .controlStrong)
    }
}
/// 还没设置快捷键：虚线框里一个加号。
public struct EmptyKeyCap: View {
    public init() {}
    public var body: some View {
        Image(systemName: "plus").font(.system(size: 10)).foregroundStyle(.quiet)
            .frame(width: 34, height: 22)
            .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(.quiet, style: StrokeStyle(lineWidth: 1, dash: [3, 3])) }
            .contentShape(.rect(cornerRadius: 6))
    }
}

/// 卡片组。`content` 里每个顶层视图算一格，格与格之间自动画线；组件行和它的动作行之间不要线，就用 `VStack(spacing: 0)` 包成一格。
public struct CardGroup<Content: View, Accessory: View>: View {
    private let title: String?, content: Content, accessory: Accessory
    /// `accessory`：标题行右侧，如 `CardGroupAddButton`。
    public init(_ title: String, @ViewBuilder content: () -> Content, @ViewBuilder accessory: () -> Accessory) {
        self.title = title; self.content = content(); self.accessory = accessory()
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let title {
                HStack(spacing: 8) {
                    Text(title).font(.system(size: 12, weight: .medium)).foregroundStyle(.quiet).accessibilityAddTraits(.isHeader)
                    if Accessory.self != EmptyView.self { Spacer(minLength: 0); accessory }
                }.padding(.horizontal, 2)
            }
            VStack(spacing: 0) {
                Group(subviews: content) { cells in
                    ForEach(cells) { cell in
                        if cell.id != cells.first?.id { Divider().padding(.horizontal, 14) }
                        cell
                    }
                }
            }
            .background(.card, in: .rect(cornerRadius: 10)).outline(10)
        }
    }
}
extension CardGroup where Accessory == EmptyView {
    public init(_ title: String? = nil, @ViewBuilder content: () -> Content) { self.title = title; self.content = content(); accessory = EmptyView() }
}
/// 卡片组标题行右侧的加号。`name` 写在旁白与悬停提示里，如「添加目录」。
public struct CardGroupAddButton: View {
    private let name: String, run: () -> Void
    public init(_ name: String, run: @escaping () -> Void) { self.name = name; self.run = run }

    public var body: some View { CardGroupButton(symbol: "plus", name: name, run: run) }
}
/// 卡片组标题行右侧的「恢复默认…」，排在加号左边。与默认不同时才放上来，点了先问再改。
public struct CardGroupRestoreButton: View {
    private let run: () -> Void
    public init(run: @escaping () -> Void) { self.run = run }

    public var body: some View { CardGroupButton(symbol: "arrow.uturn.backward", name: tr("恢复默认…"), run: run) }
}
private struct CardGroupButton: View {
    let symbol: String, name: String, run: () -> Void

    var body: some View {
        Button(action: run) {
            Image(systemName: symbol).font(.system(size: 12)).frame(width: 26, height: 22)
                .background(.control, in: .rect(cornerRadius: 6)).outline(6).contentShape(.rect(cornerRadius: 6))
        }.buttonStyle(.plain).help(name).accessibilityLabel(name)
    }
}
/// 两组卡片之间的距离。
public let cardGroupSpacing: CGFloat = 18

/// 设置里的一行：图标、名称、紧跟名称的说明、靠右的控件。
public struct SettingsRow<Detail: View, Trailing: View>: View {
    private let kind: SettingsRowKind, title: String, symbol: String?, isDimmed: Bool, minHeight: CGFloat?, detail: Detail, trailing: Trailing

    /// `isDimmed`：关掉的组件，图标与名称变灰。
    public init(_ kind: SettingsRowKind, _ title: String, symbol: String? = nil, isDimmed: Bool = false, minHeight: CGFloat? = nil,
                @ViewBuilder trailing: () -> Trailing, @ViewBuilder detail: () -> Detail) {
        self.kind = kind; self.title = title; self.symbol = symbol; self.isDimmed = isDimmed; self.minHeight = minHeight
        self.trailing = trailing(); self.detail = detail()
    }

    public var body: some View {
        HStack(spacing: 10) {
            if let symbol {
                Image(systemName: symbol).font(.system(size: kind == .shortcut ? 12 : 13)).frame(width: kind == .shortcut ? 16 : 17)
                    .foregroundStyle(isDimmed || kind == .shortcut ? AnyShapeStyle(.quiet) : AnyShapeStyle(.primary)).accessibilityHidden(true)
            }
            Text(title).font(.system(size: 13, weight: kind == .component ? .medium : .regular))
                .foregroundStyle(isDimmed || kind == .action ? AnyShapeStyle(.quiet) : AnyShapeStyle(.primary)).layoutPriority(1)
            detail.font(.system(size: 12)).foregroundStyle(.quiet)
            Spacer(minLength: 0)
            trailing
        }
        .font(.system(size: 13))
        .padding(EdgeInsets(top: kind == .action ? 0 : 6, leading: kind == .action ? 41 : 14, bottom: kind == .action ? 0 : 6, trailing: 14))
        .frame(minHeight: minHeight ?? kind.height)
    }
}
extension SettingsRow where Detail == EmptyView {
    public init(_ kind: SettingsRowKind, _ title: String, symbol: String? = nil, isDimmed: Bool = false, minHeight: CGFloat? = nil, @ViewBuilder trailing: () -> Trailing) {
        self.init(kind, title, symbol: symbol, isDimmed: isDimmed, minHeight: minHeight, trailing: trailing) { EmptyView() }
    }
}
public enum SettingsRowKind {
    /// 功能页里的一个组件，名称中粗。
    case component
    /// 组件下面的一个动作，没有图标，缩进到与组件名对齐。
    case action
    /// 快捷键页的一行，图标次要色。
    case shortcut
    /// 其余的行，如一项权限。
    case item

    var height: CGFloat { switch self { case .component, .item: 44; case .action: 34; case .shortcut: 38 } }
}

/// 选中的行的底：字不变白，只淡淡一层。整行变成强调色的选中用系统的，不用它。
public struct SelectedRowFill: View {
    /// 强调色与灰各叠多少。再浓，上面的次要文字和警告就看不清。
    static let accent = 0.12, idle = 0.6
    private let isFocused: Bool
    /// - Parameter isFocused: 键盘焦点在这一组里。
    public init(isFocused: Bool) { self.isFocused = isFocused }

    public var body: some View {
        ZStack {
            Rectangle().fill(.page)
            Rectangle().fill(isFocused ? AnyShapeStyle(.tint.opacity(Self.accent)) : AnyShapeStyle(.quaternary.opacity(Self.idle)))
        }.clipShape(.rect(cornerRadius: 8))
    }
}

/// 行尾的一小段状态。正常只有次要色的字；警告与错误带三角，一橙一红；进行中是转圈，可以不写字。
public struct StatusMark: View {
    public enum Kind: Sendable { case normal, warning, failure, busy }
    private let kind: Kind, text: String
    public init(_ kind: Kind, _ text: String = "") { self.kind = kind; self.text = text }

    public var body: some View {
        HStack(spacing: kind == .busy ? 10 : 5) {
            switch kind {
            case .normal: EmptyView()
            case .warning, .failure: Image(systemName: "exclamationmark.triangle").font(.system(size: 12))
            case .busy: ProgressView().controlSize(.small)
            }
            if !text.isEmpty { Text(text).font(.system(size: 12, weight: isTrouble ? .medium : .regular)).lineLimit(1) }
        }
        .foregroundStyle(kind == .warning ? AnyShapeStyle(.warning) : kind == .failure ? AnyShapeStyle(.failure) : AnyShapeStyle(.quiet))
        .help(isTrouble ? text : "")   // 放不下时截断，全文在提示里
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(text.isEmpty && kind == .busy ? tr("进行中") : text)
    }
    private var isTrouble: Bool { kind == .warning || kind == .failure }
}
