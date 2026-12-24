import AppKit
import Contracts
import Selection

extension Bench {
    /// 登记选区替身，连同挂附属卡的能力。
    public func addSelection() -> FakeSelection {
        _ = NSApplication.shared
        let selection = FakeSelection()
        capabilities.register(.selection) { selection.owner = $0; return selection }
        capabilities.register(.selectionAccessory) { selection.accessories(for: $0) }
        return selection
    }
}
