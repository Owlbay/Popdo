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

/// 界面跟不跟得上换主题（规格 C11），浅深各一次：按默认主题建好、画过，再换到暖色，应与直接按暖色建的逐像素相同，也该与换之前不同。返回没做到的，全对是空的。
///
/// 换着主题时不能挂起，所以 `make` 要用的东西先备齐；要等一轮才画出来的，这里嵌着跑一小段消息循环。画面里不能有转圈，它每次停的格不一样。
/// - Parameter onPage: 右下角露出来的该是页面底。忘了垫底时，换过去的与直接建的露的都是系统的灰白底，比不出来，要单独看。
@MainActor public func themeFaults(_ name: String, onPage: Bool = false, in window: () throws -> NSWindow) async rethrows -> [String] {
    func picture(_ window: NSWindow) -> CGImage {
        window.contentView?.layoutSubtreeIfNeeded()
        RunLoop.current.run(until: .now + 0.03)
        return Offscreen.image(of: window.contentView!.superview!)
    }
    func bytes(_ image: CGImage) -> CFData { image.dataProvider!.data! }
    /// 看离角 10 点的地方：面板四周至少留 16，窗口的圆角也切不到这里。
    func showsPage(_ image: CGImage, _ look: NSAppearance.Name) -> Bool {
        var page: [UInt8] = []
        NSAppearance(named: look)!.performAsCurrentDrawingAppearance {
            let color = NSColor.page.usingColorSpace(.sRGB)!
            page = [color.redComponent, color.greenComponent, color.blueComponent].map { UInt8(($0 * 255).rounded()) }
        }
        return Array(TestImage.pixel(image, image.width - 20, image.height - 20).prefix(3)) == page
    }
    _ = NSScroller.preferredScrollerStyle   // 接着鼠标时，刚启动的进程过一会儿才知道滚动条要占宽，前后两次就排得不一样；先问一声
    var faults: [String] = []
    for (look, title) in [(NSAppearance.Name.aqua, "浅色"), (.darkAqua, "深色")] {
        func make() throws -> NSWindow { let made = try window(); made.appearance = NSAppearance(named: look); return made }
        try? await Task.sleep(for: .milliseconds(50))   // 画一次占着主线程不短，让并行着的、掐时间的测试先走
        try themed {
            let old = try make(), before = picture(old)
            try themed(.all[1]) {
                LookState.refresh(old)
                let after = picture(old), fresh = picture(try make())
                if bytes(after) != bytes(fresh) { faults.append("\(name)，\(title)：没有跟上") }
                if bytes(after) == bytes(before) { faults.append("\(name)，\(title)：没有变") }
                if onPage, !showsPage(after, look) { faults.append("\(name)，\(title)：露出来的不是页面底") }
            }
        }
    }
    return faults
}
/// 同上，放进 `Offscreen` 里画。不给的宽、高由内容决定。
@MainActor public func themeFaults(_ name: String, width: CGFloat? = nil, height: CGFloat? = nil, of view: () throws -> NSView) async rethrows -> [String] {
    try await themeFaults(name) { Offscreen.host(try view(), width: width, height: height).window }
}
/// 输入框的占位字是不是各主题的 `quiet`：三套主题、浅深依次换过去，每次取色。返回不是的，全对是空的。输入框要空着，并且已经放进窗口。
@MainActor public func placeholderFaults(_ field: NSTextField) -> [String] {
    var faults: [String] = []
    for (look, title) in [(NSAppearance.Name.aqua, "浅色"), (.darkAqua, "深色")] {
        field.window!.appearance = NSAppearance(named: look)
        for theme in Theme.all { themed(theme) {
            LookState.refresh(field.window!)
            field.window!.contentView!.layoutSubtreeIfNeeded()
            RunLoop.current.run(until: .now + 0.03)   // 嵌在 SwiftUI 里的，深浅要晚一拍才传到
            let image = Offscreen.image(of: field), text = (field as? NSSearchField)?.searchTextBounds ?? field.bounds   // 不算查找图标
            let quiet = (look == .aqua ? theme.light : theme.dark).quiet.nsColor
            let wanted = [quiet.redComponent, quiet.greenComponent, quiet.blueComponent].map { UInt8(($0 * 255).rounded()) }
            if !TestImage.colors(image, in: text.applying(CGAffineTransform(scaleX: 2, y: 2))).contains(wanted) { faults.append("\(title) \(theme.name)") }
        } }
    }
    return faults
}
/// 窗口里每个输入框的底：默认主题是系统的，其余主题是 `control`，三套主题、浅深依次换过去。看字上面 2 点的地方，字与占位字都碰不到。返回不对的，全对是空的；一个输入框都没有也算不对。
@MainActor public func fieldFaults(in window: NSWindow) async -> [String] {
    func fields(_ view: NSView) -> [NSTextField] { (view as? NSTextField).map { $0.isEditable ? [$0] : [] } ?? view.subviews.flatMap(fields) }
    var faults: [String] = []
    for (look, title) in [(NSAppearance.Name.aqua, "浅色"), (.darkAqua, "深色")] {
        window.appearance = NSAppearance(named: look)
        for theme in Theme.all {
            try? await Task.sleep(for: .milliseconds(50))   // 同上，让一让
            themed(theme) {
                LookState.refresh(window)
                let content = window.contentView!, found = fields(content)
                content.layoutSubtreeIfNeeded()
                RunLoop.current.run(until: .now + 0.03)
                if found.isEmpty { faults.append("\(title) \(theme.name)：没有输入框") }
                let image = Offscreen.image(of: content), control = (look == .aqua ? theme.light : theme.dark).control.nsColor
                let wanted = [control.redComponent, control.greenComponent, control.blueComponent].map { UInt8(($0 * 255).rounded()) }
                for (index, field) in found.enumerated() {
                    let text = content.convert(field.cell!.drawingRect(forBounds: field.bounds), from: field), top = content.isFlipped ? text.minY - 2 : content.bounds.height - text.maxY - 2
                    let isThemed = Array(TestImage.pixel(image, Int(text.midX * 2), Int(top * 2)).prefix(3)) == wanted
                    if isThemed == (theme.id == Theme.all[0].id) { faults.append("\(title) \(theme.name)：第 \(index + 1) 个") }
                }
            }
        }
    }
    return faults
}
/// 三套主题各配浅深，做出来的东西有几种。会进文件、剪贴板与别的应用的，应当只有一种（规格 C12）。
@MainActor public func themeVariants(_ make: () throws -> Data) throws -> Int {
    var made: Set<Data> = []
    for look in [NSAppearance.Name.aqua, .darkAqua] {
        for theme in Theme.all {
            var data = Result<Data, any Error>.failure(CancellationError())
            themed(theme) { NSAppearance(named: look)!.performAsCurrentDrawingAppearance { data = Result(catching: make) } }
            made.insert(try data.get())
        }
    }
    return made.count
}
