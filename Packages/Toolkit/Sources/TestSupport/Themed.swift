import AppKit
@_spi(Appearance) import Look
import SwiftUI

/// 换上某个样子，跑一段，再还原。当前样子全应用只有一份，测试又是并行的，所以这一段里不许挂起；要换主题的测试都用它，导入时写 `@_spi(Appearance) import`。
/// 可以套着用：外面建好界面，里面换成别的，再 `follow` 刷新。
/// - Parameters:
///   - increasesContrast: 「增强对比度」。系统里真实的开关不看也不动。
///   - reducesTransparency: 「降低透明度」，同上。
@_spi(Appearance) @MainActor public func themed<T>(_ theme: Theme = .all[0], increasesContrast: Bool = false, reducesTransparency: Bool = false, _ body: @MainActor () throws -> T) rethrows -> T {
    let old = LookState.current
    apply(LookState(theme: theme, increasesContrast: increasesContrast, reducesTransparency: reducesTransparency))
    defer { apply(old) }
    return try body()
}
/// 与正式的换法一样关掉动画，否则颜色会慢慢过渡，拍到的是半路。
@MainActor private func apply(_ state: LookState) {
    var still = Transaction()
    still.disablesAnimations = true
    CATransaction.begin(); defer { CATransaction.commit() }
    CATransaction.setDisableActions(true)
    withTransaction(still) { LookState.apply(state) }
}

extension Offscreen {
    /// 换了样子以后，用产品里的同一个办法刷新整扇窗口，并排版好。
    public func follow() {
        LookState.refresh(window)
        view.layoutSubtreeIfNeeded()
    }
}
