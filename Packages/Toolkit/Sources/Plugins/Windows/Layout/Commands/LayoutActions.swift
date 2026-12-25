import Contracts
import Words

extension Identifier where Tag == EntryTag {
    /// 拖动吸附松手。
    static var windowSnap: Self { "windows.snap" }
    /// 布局面板，以及结果提示上的按钮。
    static var windowPanel: Self { "windows.panel" }
}

extension LayoutAction {
    var id: ActionID { ActionID("windows.\(rawValue)") }
    init?(_ id: ActionID) {
        guard let action = Self.allCases.first(where: { $0.id == id }) else { return nil }
        self = action
    }

    var descriptor: ActionDescriptor {
        ActionDescriptor(id: id, title: label(), aliases: aliases, symbol: symbol, usesTarget: true,
                         entries: [.menu, .search, .hotkey, .windowSnap, .windowPanel], permissions: [.accessibility], effects: [.controlsOtherApp],
                         placement: .init(.more, order, section: section), suggestedKey: suggestedKey)
    }
    /// 三分类的编号不带方向：换到竖屏上键与热区照用。标题用横屏的，竖屏的叫法写在这里，也搜得到。
    /// 只叫「窗口布局」的几个，前面都写上名称：英文的别名各不相同，靠它分成几条。
    private var aliases: Synonyms {
        switch self {
        case .leftHalf: synonyms("窗口靠左、左分屏")
        case .rightHalf: synonyms("窗口靠右、右分屏")
        case .topHalf: synonyms("窗口靠上")
        case .bottomHalf: synonyms("窗口靠下")
        case .maximize: synonyms("铺满屏幕")
        case .maxHeight: synonyms("撑满高度")
        case .restore: synonyms("还原窗口、撤销布局")
        case .previousDisplay: synonyms("移到上一个显示器")
        case .nextDisplay: synonyms("移到下一个显示器")
        case .center: synonyms("居中、窗口布局")
        case .topLeft: synonyms("左上角、窗口布局")
        case .topRight: synonyms("右上角、窗口布局")
        case .bottomLeft: synonyms("左下角、窗口布局")
        case .bottomRight: synonyms("右下角、窗口布局")
        case .larger: synonyms("放大、窗口布局")
        case .smaller: synonyms("缩小、窗口布局")
        case .firstThird: synonyms("左三分之一、窗口布局、上三分之一")
        case .centerThird: synonyms("中三分之一、窗口布局")
        case .lastThird: synonyms("右三分之一、窗口布局、下三分之一")
        case .firstTwoThirds: synonyms("左三分之二、窗口布局、上三分之二")
        case .lastTwoThirds: synonyms("右三分之二、窗口布局、下三分之二")
        }
    }
    /// 菜单里的段：半屏、四角、三分、居中与大小、换屏、还原。段内照 `allCases` 的次序。
    private var section: Int {
        switch self {
        case .leftHalf, .rightHalf, .topHalf, .bottomHalf: 0
        case .topLeft, .topRight, .bottomLeft, .bottomRight: 1
        case .firstThird, .centerThird, .lastThird, .firstTwoThirds, .lastTwoThirds: 2
        case .center, .maximize, .maxHeight, .larger, .smaller: 3
        case .previousDisplay, .nextDisplay: 4
        case .restore: 5
        }
    }
    private var order: Int { 200 + section * 30 + Self.allCases.firstIndex(of: self)! }
    var symbol: String {
        switch self {
        case .leftHalf: "inset.filled.lefthalf.rectangle"
        case .rightHalf: "inset.filled.righthalf.rectangle"
        case .topHalf: "inset.filled.tophalf.rectangle"
        case .bottomHalf: "inset.filled.bottomhalf.rectangle"
        case .center: "inset.filled.center.rectangle"
        case .maximize: "inset.filled.rectangle"
        case .maxHeight: "chevron.up.chevron.down"
        case .topLeft: "inset.filled.topleft.rectangle"
        case .topRight: "inset.filled.topright.rectangle"
        case .bottomLeft: "inset.filled.bottomleft.rectangle"
        case .bottomRight: "inset.filled.bottomright.rectangle"
        case .larger: "plus"
        case .smaller: "minus"
        case .restore: "arrow.uturn.backward"
        case .firstThird: "inset.filled.leftthird.rectangle"
        case .centerThird: "rectangle.split.3x1"
        case .lastThird: "inset.filled.rightthird.rectangle"
        case .firstTwoThirds: "sidebar.right"
        case .lastTwoThirds: "sidebar.left"
        case .previousDisplay: "inset.filled.lefthalf.arrow.left.rectangle"
        case .nextDisplay: "inset.filled.righthalf.arrow.right.rectangle"
        }
    }
    /// 只是建议，本组件不绑任何键。键码取自 HIToolbox/Events.h。
    private var suggestedKey: KeyCombo? {
        let key: UInt16? = switch self {
        case .leftHalf, .previousDisplay: 0x7B
        case .rightHalf, .nextDisplay: 0x7C
        case .topHalf: 0x7E
        case .bottomHalf: 0x7D
        case .center: 0x08
        case .maximize: 0x24
        case .topLeft: 0x12
        case .topRight: 0x13
        case .bottomLeft: 0x14
        case .bottomRight: 0x15
        case .restore: 0x33
        case .firstThird: 0x02
        case .centerThird: 0x03
        case .lastThird: 0x05
        case .firstTwoThirds: 0x0E
        case .lastTwoThirds: 0x11
        case .maxHeight, .larger, .smaller: nil
        }
        return key.map { KeyCombo($0, section == 4 ? [.control, .option, .shift] : [.control, .option]) }
    }
}
