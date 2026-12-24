import CoreGraphics

extension DisplayLayout {
    /// 先从左到右，同一列里从上到下（WIN-12）。中心落在一列第一块屏的横向范围内就算同一列，上下叠放时没对齐也算。
    var ordered: [Display] {
        var columns: [[Display]] = []
        for display in displays.sorted(by: { ($0.frame.minX, $0.frame.minY) < ($1.frame.minX, $1.frame.minY) }) {
            if let index = columns.firstIndex(where: { ($0[0].frame.minX..<$0[0].frame.maxX).contains(display.frame.midX) }) { columns[index].append(display) } else { columns.append([display]) }
        }
        return columns.flatMap { $0.sorted { $0.frame.minY < $1.frame.minY } }
    }
    /// 往后数 `step` 块，到头接着从另一头数；只有一块屏时没有。
    func neighbor(of display: Display, step: Int) -> Display? {
        let all = ordered
        guard all.count > 1, let index = all.firstIndex(of: display) else { return nil }
        return all[(index + step + all.count) % all.count]
    }
}

extension LayoutAction {
    /// 换到前一块还是后一块屏；不换屏的为 nil。
    var displayStep: Int? { self == .previousDisplay ? -1 : self == .nextDisplay ? 1 : nil }
}
