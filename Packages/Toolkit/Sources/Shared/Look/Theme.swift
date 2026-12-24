import AppKit
import SwiftUI
import Synchronization

/// 一套完整的界面颜色，自带浅、深两份。加一套只在 `Themes.swift` 的数组末尾加一项。
@_spi(Appearance) public struct Theme: Identifiable, Equatable, Sendable {
    /// 用户的选择记的是它，发布以后不改。
    public let id: String
    public var name: String, light: Palette, dark: Palette
}

/// 一份颜色，名字与 `Colors.swift` 的用途名一一对应。全部必填，少写一个编译不过。
@_spi(Appearance) public struct Palette: Equatable, Sendable {
    public var page, sidebar, topBar, card, stage, control, controlStrong, segment, plate, warningFill: RGB
    public var quiet, warning, failure, success: RGB
}

/// 不透明的一个颜色，写作 `0xRRGGBB`。
@_spi(Appearance) public struct RGB: ExpressibleByIntegerLiteral, Equatable, Sendable {
    let hex: UInt32
    public init(integerLiteral value: UInt32) { hex = value }
    public var nsColor: NSColor { NSColor(hex: hex) }
    public var color: Color { Color(nsColor: nsColor) }
}

/// 当前样子：全应用只有一份，任何线程都能读。
@_spi(Appearance) public struct LookState: Equatable, Sendable {
    public var theme: Theme
    public var increasesContrast: Bool, reducesTransparency: Bool
    public init(theme: Theme, increasesContrast: Bool, reducesTransparency: Bool) {
        self.theme = theme; self.increasesContrast = increasesContrast; self.reducesTransparency = reducesTransparency
    }

    public static var current: LookState { LookStore.shared.state }
    /// 换成别的样子。SwiftUI 自己跟上；AppKit 的视图还要对每扇窗口叫一次 `refresh`。
    @MainActor public static func apply(_ state: LookState) { LookStore.shared.apply(state) }

    /// 跟上当前样子：整扇窗口。
    @MainActor public static func refresh(_ window: NSWindow) {
        if let content = window.contentView { refresh(content.superview ?? content) }   // 连标题栏里的一起
        window.backgroundColor = window.backgroundColor
    }
    /// 跟上当前样子：一个视图和它里面的全部。
    @MainActor public static func refresh(_ view: NSView) {
        view.needsDisplay = true
        view.subviews.forEach(refresh)
    }

    /// 浮条底要不要做成不透明。
    var isSolid: Bool { increasesContrast || reducesTransparency }
}

/// 当前样子放在哪里，以及 SwiftUI 那边的一批颜色对象。
/// SwiftUI 只认得「颜色对象换了」，所以当前样子一变就整批作废；AppKit 的对象长期不变，见 `Colors.swift`。
final class LookStore: Observable, Sendable {
    static let shared = LookStore()
    private struct Content { let state: LookState; var colors: [Hue: Color] = [:] }
    private let content: Mutex<Content>
    private let registrar = ObservationRegistrar()
    private init() {
        let workspace = NSWorkspace.shared
        content = Mutex(Content(state: LookState(theme: Theme.all[0], increasesContrast: workspace.accessibilityDisplayShouldIncreaseContrast, reducesTransparency: workspace.accessibilityDisplayShouldReduceTransparency)))
    }

    var state: LookState { content.withLock { $0.state } }
    func apply(_ state: LookState) {
        if state == self.state { return }
        registrar.withMutation(of: self, keyPath: \.observed) { content.withLock { $0 = Content(state: state) } }
    }
    /// 取的时候登记依赖，所以要在 `body` 里现取。
    var observed: LookState { registrar.access(self, keyPath: \.observed); return state }
    func color(_ hue: Hue) -> Color {
        registrar.access(self, keyPath: \.observed)
        return content.withLock {
            if let color = $0.colors[hue] { return color }
            let state = $0.state, color = Color(nsColor: NSColor { hue.resolve(state, isDark: $0) })
            $0.colors[hue] = color
            return color
        }
    }
}
