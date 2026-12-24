import CoreGraphics

/// 换屏时的换算，全程用逻辑点，缩放不同的屏之间不必另算。
extension Geometry {
    /// 正好摆在某个分区里就在新屏上按同一个动作重算，左中右在竖屏上因此成了上中下；否则按相对位置搬过去。
    static func crossed(_ rect: CGRect, from old: Display, to new: Display, settings: LayoutSettings, canResize: Bool) -> CGRect {
        // 半屏连按出来的三分之二、三分之一也认。
        for step in 0..<3 where canResize {
            if let action = knownAction(of: rect, on: old, settings: settings, step: step), let target = target(for: action, current: rect, on: new, settings: settings, step: step) { return target }
        }
        return carried(rect, from: old, to: new, canResize: canResize)
    }
    /// 大小不变，中心在可用区里的相对位置不变，整个留在可用区内；比新屏大的截到放得下为止。
    static func carried(_ rect: CGRect, from old: Display, to new: Display, canResize: Bool) -> CGRect {
        let (before, now) = (old.visible, new.visible)
        let size = canResize ? CGSize(width: min(rect.width, now.width), height: min(rect.height, now.height)) : rect.size
        let center = CGPoint(x: now.minX + (rect.midX - before.minX) / before.width * now.width, y: now.minY + (rect.midY - before.minY) / before.height * now.height)
        return centered(size, at: center, in: now)
    }
}
