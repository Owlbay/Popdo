import Contracts
import Observation
import SwiftUI

/// 一个功能页上的设置区。页面出现时每块各造一个上下文，消失（换页、关窗）即关掉，不留订阅，也不留占用（A30）。
@MainActor @Observable final class FeatureSections {
    struct Item: Identifiable {
        let id: Int, section: SettingsSection, context: SettingsContext
        /// 只造一次：每次刷新都重造的话，设置区的初始状态会跟着白造一遍。
        let view: AnyView
    }
    private(set) var items: [Item] = []
    /// 要停在哪一处，设置区据此标出那一行。
    var anchor: String?

    /// 造不出上下文的那块不显示。
    func open(_ sections: [SettingsSection], context: (ComponentID) -> SettingsContext?) {
        close()
        items = sections.enumerated().compactMap { index, section in
            context(section.component).map { Item(id: index, section: section, context: $0, view: section.view($0)) }
        }
    }
    /// 登记里没写哪一块对应哪个锚点，所以整页都送，各块只认自己的参数。
    func deliver(_ argument: String) { items.forEach { $0.context.deliver(argument) } }
    func close() {
        items.forEach { $0.context.close() }
        items = []; anchor = nil
    }
    /// 页面没说一声就没了的话，也不能把租约留在账上。
    isolated deinit { items.forEach { $0.context.close() } }

    /// 自己摆着这个动作键帽的那一块。没显示出来的不算，动作照旧成行。
    func placing(_ action: ActionID) -> Item? { items.first { $0.section.actions.contains(action) } }

    func below(_ id: ComponentID) -> [Item] { items.filter { if case .below = $0.section.slot { $0.section.component == id } else { false } } }
    func afterActions(_ id: ComponentID) -> [Item] { items.filter { if case .afterActions = $0.section.slot { $0.section.component == id } else { false } } }
    func trailing(_ id: ComponentID) -> [Item] { items.filter { if case .trailing = $0.section.slot { $0.section.component == id } else { false } } }
    /// 组件卡之后的各块，次序相同的按登记先后。
    var pages: [Item] {
        items.compactMap { item in if case .page(let order) = item.section.slot { (order, item) } else { nil } }.sorted { ($0.0, $0.1.id) < ($1.0, $1.1.id) }.map(\.1)
    }
}

/// 竖排，相邻两格之间一条线；没有高度的那格连同它的线都不出现。`content` 按「线、内容、线、内容……」写，第一条不会画出来。
/// 不直接交给 `CardGroup`：它不看高度，什么都没显示的设置区会多出一条线。
struct Lined: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let sizes = subviews.map { $0.sizeThatFits(ProposedViewSize(width: proposal.width, height: nil)) }
        return CGSize(width: proposal.width ?? sizes.map(\.width).max() ?? 0, height: shown(sizes).reduce(0) { $0 + sizes[$1].height })
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let width = ProposedViewSize(width: bounds.width, height: nil), sizes = subviews.map { $0.sizeThatFits(width) }, shown = Set(shown(sizes))
        var y = bounds.minY
        for index in subviews.indices {
            subviews[index].place(at: CGPoint(x: bounds.minX, y: y), proposal: shown.contains(index) || index % 2 == 1 ? width : .zero)   // 宽为零的线画不出来
            if shown.contains(index) { y += sizes[index].height }
        }
    }
    private func shown(_ sizes: [CGSize]) -> [Int] {
        let filled = stride(from: 1, to: sizes.count, by: 2).filter { sizes[$0].height > 0 }
        return filled.enumerated().flatMap { $0.offset == 0 ? [$0.element] : [$0.element - 1, $0.element] }
    }
}

/// 第二个视图跟在第一个下面；第一个没有高度时第二个也不出现。
struct Followed: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = ProposedViewSize(width: proposal.width, height: nil), first = subviews[0].sizeThatFits(width)
        guard first.height > 0, subviews.count > 1 else { return first }
        return CGSize(width: first.width, height: first.height + subviews[1].sizeThatFits(width).height)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let width = ProposedViewSize(width: bounds.width, height: nil), height = subviews[0].sizeThatFits(width).height
        subviews[0].place(at: bounds.origin, proposal: width)
        guard subviews.count > 1 else { return }
        subviews[1].place(at: CGPoint(x: bounds.minX, y: bounds.minY + height), proposal: height > 0 ? width : .zero)   // 宽为零的线画不出来
    }
}
