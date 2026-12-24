import Contracts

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

    /// 换屏由多屏那张卡（T38）接上，在那之前菜单、搜索、设置页都不出现，也不占键。
    var isDelivered: Bool { self != .previousDisplay && self != .nextDisplay }

    var descriptor: ActionDescriptor {
        // 三分类的编号不带方向：换到竖屏上键与热区照用。标题用横屏的，竖屏的叫法也搜得到。
        let portrait = title(isPortrait: true)
        return ActionDescriptor(id: id, title: title(), aliases: aliases + (portrait == title() ? [] : [portrait]), symbol: symbol, usesTarget: true,
                                entries: [.menu, .search, .hotkey, .windowSnap, .windowPanel], permissions: [.accessibility], effects: [.controlsOtherApp],
                                placement: .init(.more, order, section: section), suggestedKey: suggestedKey)
    }
    private var aliases: [String] {
        switch self {
        case .leftHalf: ["窗口靠左", "左分屏"]
        case .rightHalf: ["窗口靠右", "右分屏"]
        case .topHalf: ["窗口靠上"]
        case .bottomHalf: ["窗口靠下"]
        case .maximize: ["铺满屏幕"]
        case .maxHeight: ["撑满高度"]
        case .restore: ["还原窗口", "撤销布局"]
        case .previousDisplay: ["移到上一个显示器"]
        case .nextDisplay: ["移到下一个显示器"]
        default: ["窗口布局"]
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
    private var symbol: String {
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
