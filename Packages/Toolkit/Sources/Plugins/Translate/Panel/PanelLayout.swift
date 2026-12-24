import CoreGraphics

package enum PanelLayout {
    /// 原文与译文左右并排，或上下排。上下排时语言选择另起一行。
    package enum Arrangement { case columns, rows }
    package static func arrangement(width: CGFloat) -> Arrangement { width >= 640 ? .columns : .rows }

    package static let standard = CGSize(width: 820, height: 300)
    /// 两种排法里较小的那个。窗口只认一个固定的最小尺寸，上下排还差的高度由 `clamp` 补。
    package static let minimum = CGSize(width: 360, height: 300)
    /// 上下排要多一行语言选择，所以更高才放得下。
    package static func clamp(_ size: CGSize) -> CGSize {
        let width = max(size.width, minimum.width)
        return CGSize(width: width, height: max(size.height, arrangement(width: width) == .columns ? minimum.height : 360))
    }
}
