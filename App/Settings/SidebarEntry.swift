import struct Contracts.SearchNames   // 整个导入的话，下面的 Content 会与契约里的同名
import SwiftUI

/// 设置里的一页：侧栏怎么列它、能查到它的什么、内容是什么。框架只认这个值，不认识具体页面。
struct SidebarEntry: Identifiable {
    enum Section { case general, feature }
    /// 查找时能命中的一个动作。
    struct Action {
        let title: String
        var aliases: [String] = []
        /// 其他界面语言里的叫法，下同。
        var searchNames = SearchNames()
        /// 命中后标出页面里的哪一块，与页面上 `searchMark(_:)` 用的是同一个值。直接用 `ComponentID`、`ActionID`，两者原文相同也不会混。
        let mark: AnyHashable
    }
    struct Component {
        let title: String
        var aliases: [String] = []
        var searchNames = SearchNames()
        let mark: AnyHashable
        var actions: [Action] = []
        /// false：页面上没有它的行（功能的公共部分），只能查到它的动作。
        var isListed = true
    }

    let id: String, title: String, symbol: String, section: Section
    var searchNames = SearchNames()
    /// 用户关掉的功能。
    var isDimmed = false
    /// 有进行中的任务或占着资源，不是「有实例」。
    var isRunning = false
    var needsAttention = false
    /// false：平时不列，用 `present` 打开它时才出现，关窗后消失。
    var isListed = true
    /// 页面自己有查找框，停在这一页时 ⌘F 归它。
    var hasFind = false
    var components: [Component] = []
    let content: @MainActor () -> AnyView

    init(_ id: String, _ title: String, symbol: String, section: Section, isDimmed: Bool = false, isRunning: Bool = false, needsAttention: Bool = false,
         isListed: Bool = true, hasFind: Bool = false, searchNames: SearchNames = SearchNames(), components: [Component] = [], @ViewBuilder content: @escaping @MainActor () -> some View) {
        self.id = id; self.title = title; self.symbol = symbol; self.section = section
        self.isDimmed = isDimmed; self.isRunning = isRunning; self.needsAttention = needsAttention; self.isListed = isListed
        self.hasFind = hasFind; self.searchNames = searchNames
        self.components = components
        self.content = { AnyView(content()) }
    }
}

extension EnvironmentValues {
    /// 查找命中、要在页面里标出来的那一块。
    @Entry var searchMark: AnyHashable? = nil
}
extension View {
    /// 页面里能被查找标出来的一块：动作用它那一行，组件用组件行连同动作行的整块。命中时描 2 点强调色边，并滚到看得见的地方。
    func searchMark(_ id: some Hashable) -> some View { modifier(SearchMark(id: AnyHashable(id))) }
}
private struct SearchMark: ViewModifier {
    @Environment(\.searchMark) private var mark
    let id: AnyHashable
    func body(content: Content) -> some View {
        content.overlay { if mark == id { RoundedRectangle(cornerRadius: 10).strokeBorder(.tint, lineWidth: 2).allowsHitTesting(false) } }.id(id)
    }
}
