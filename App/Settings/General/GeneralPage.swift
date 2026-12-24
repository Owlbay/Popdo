import Look
import SwiftUI

/// 设置里的「通用」页。
struct GeneralPage: View {
    let appearance: AppearanceCenter

    var body: some View {
        VStack(spacing: 0) {
            PageHeader("通用")
            ScrollView {
                VStack(spacing: cardGroupSpacing) { AppearanceRows(center: appearance) }
                    .padding(EdgeInsets(top: 4, leading: 24, bottom: 24, trailing: 24))
            }
        }
    }

    static func entry(_ appearance: AppearanceCenter) -> SidebarEntry {
        SidebarEntry("general", "通用", symbol: "gearshape", section: .general, components: AppearanceRows.searchItems(appearance)) { GeneralPage(appearance: appearance) }
    }
}
