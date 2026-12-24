import CoreGraphics

extension DisplayLayout {
    /// 窗口算在哪块屏上：相交面积最大的；并列时取指针所在的那块（WIN-12）。整个在屏幕外时也按指针。
    func current(for rect: CGRect, pointer: CGPoint) -> Display? {
        func overlap(_ display: Display) -> CGFloat { let common = display.frame.intersection(rect); return common.width * common.height }
        let most = displays.map(overlap).max() ?? 0, candidates = displays.filter { overlap($0) == most }
        return candidates.first { $0.frame.contains(pointer) } ?? candidates.first
    }
}
