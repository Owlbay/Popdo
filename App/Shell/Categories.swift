import AppWords
import Contracts

/// 功能归到哪一类，快捷键页按它分组。
enum ActionCategory: String, CaseIterable {
    case find, image, language, record, window, other
    var title: String {
        switch self { case .find: tr("查找"); case .image: tr("图片"); case .language: tr("语言"); case .record: tr("录制"); case .window: tr("窗口"); case .other: tr("其他") }
    }

    private static let plugins: [PluginID: Self] = [
        "search": .find, "phrases": .find, "clipboard": .find, "shortcuts": .find, "capture": .image, "ocr": .language, "translate": .language, "speech": .language,
        "record": .record, "windows": .window,
    ]
    /// 没有映射的功能返回 nil，由界面用功能名作组名。
    static func of(_ action: ActionID, in catalog: Catalog) -> Self? {
        guard let owner = catalog.owner(of: action), owner != .host else { return action == "host.search" ? .find : .other }
        return catalog.plugin(of: owner).flatMap { plugins[$0] }
    }
}

/// 菜单「全部工具」里的段，声明的次序就是段的次序。「图片」拆成两段，「录制」「窗口」并成一段，其余与类别一致。
enum ToolSection: CaseIterable {
    case find, shot, edit, language, record, unmapped, manage

    private static func of(_ action: ActionID, in catalog: Catalog) -> Self {
        switch ActionCategory.of(action, in: catalog) {
        case .find: .find
        case .image: ["capture.editor", "capture.pin"].contains(catalog.owner(of: action)) ? .edit : .shot
        case .language: .language
        case .record, .window: .record
        case .other: .manage
        case nil: .unmapped
        }
    }
    /// 分好段的动作，没有空段。段内先按组件再按动作自己的次序：各组件的 `placement` 各编各的号，直接混排会穿插。
    static func split(_ actions: [ActionDescriptor], in catalog: Catalog) -> [[ActionDescriptor]] {
        let sorted: [ActionDescriptor] = ([.host] + catalog.components.map(\.id)).flatMap { owner in actions.filter { catalog.owner(of: $0.id) == owner } }
        let groups = Dictionary(grouping: sorted) { of($0.id, in: catalog) }
        return allCases.compactMap { groups[$0] }
    }
}
