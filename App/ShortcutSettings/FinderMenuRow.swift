import AppWords
import Contracts
import KeyDirectory
import Look
import SwiftUI
import SystemKeys

/// 访达右键菜单里「用 Popdo 处理…」的键。服务的键归系统管，这里只读不录。
enum FinderMenuKey: Equatable {
    /// 系统的键还没读到。这时不能写「未设置」。
    case reading
    case unset
    case set(Keystroke)

    /// 系统按「应用编号 - 没翻译过的标题 - 方法名」记服务，所以不按看到的标题认。编号取运行中的应用：测试版与正式版不同。
    static var entry: KeyEntry.ID { "service:\(Bundle.main.bundleIdentifier ?? "(null)") - 用 Popdo 处理… - handleFile" }   // 不译：系统记它用的原文

    init(_ snapshot: KeySnapshot?) {
        guard let snapshot, snapshot.hasSystem else { self = .reading; return }
        self = snapshot.entries.first { $0.id == Self.entry }?.keys.first.map(Self.set) ?? .unset
    }

    static var title: String { tr("用 Popdo 处理…") }
    static var group: String { tr("访达右键菜单") }

    /// 页内查找认菜单项名、组名、「服务」与设好的键。
    @MainActor func matches(_ query: String) -> Bool {
        let title = name("用 Popdo 处理…"), group = name("访达右键菜单"), service = name("服务")
        var row = ActionDescriptor(id: "", title: title.text, aliases: [group.text, service.text])
        row.searchNames = SearchNames(title: title.others, aliases: group.others + service.others)
        if !CommandSearch.rank([row], query: query).isEmpty { return true }
        return if case .set(let key) = self { key.combo.matches(query) } else { false }
    }
}

extension ShortcutModel {
    var showsFinderMenu: Bool { finderKey.matches(query) }
}

struct FinderMenuCard: View {
    let key: FinderMenuKey

    var body: some View {
        CardGroup(FinderMenuKey.group) {
            SettingsRow(.shortcut, FinderMenuKey.title, symbol: "filemenu.and.selection") {
                switch key {
                case .reading: Text(tr("正在读取")).font(.system(size: 12)).foregroundStyle(.quiet)
                case .unset: Text(tr("未设置")).font(.system(size: 12)).foregroundStyle(.quiet)
                case .set(let key): KeyCap(key.displayText).accessibilityLabel(key.spokenText)
                }
                Button { SystemKeySettings.services.open() } label: { Text(tr("系统设置…")).font(.system(size: 12)) }
            }
            .accessibilityElement(children: .contain).accessibilityLabel(FinderMenuKey.title)
        }
    }
}
