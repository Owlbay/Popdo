import CaptureShelf
import SwiftUI

extension Registration {
    /// 数据目录、偏好、系统事件、幕布、剪贴板、图片文件、交接都是宿主已有的能力，不另登记服务。
    static let shelf = Registration(plugin: "capture", components: [ShelfComponent.self],
                                    settings: [SettingsSection(component: ShelfComponent.manifest.id, slot: .afterActions) { AnyView(ShelfSettingsView(context: $0)) }])
}
