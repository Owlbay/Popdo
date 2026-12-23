import SwiftUI

/// 设置页的页头：标题，右侧可放控件。页面自己放在内容顶上，不跟着滚动。
struct PageHeader<Trailing: View>: View {
    private let title: String, trailing: Trailing
    init(_ title: String, @ViewBuilder trailing: () -> Trailing) { self.title = title; self.trailing = trailing() }

    var body: some View {
        HStack(spacing: 12) {
            Text(title).font(.system(size: 20, weight: .semibold)).lineLimit(1).accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            trailing
        }
        .padding(.horizontal, 24)
        .frame(height: 60)
    }
}
extension PageHeader where Trailing == EmptyView {
    init(_ title: String) { self.init(title) { EmptyView() } }
}
