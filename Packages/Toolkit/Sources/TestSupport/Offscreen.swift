import AppKit
@_spi(Appearance) import Look
import SwiftUI

/// 把界面放进一扇从不显示的窗口里排版、量尺寸、找控件、出图。不打扰用户，随时能跑。
/// 状态变化要晚一拍才到 SwiftUI 界面上，用 `eventually { … }` 等它。
@MainActor public final class Offscreen {
    /// 可以拿来分发按键、改第一响应者。要它显示时什么也不做。
    public let window: NSWindow
    public let view: NSView

    /// 不给的宽、高由内容决定。
    public static func host(_ view: some View, width: CGFloat? = nil, height: CGFloat? = nil, _ appearance: NSAppearance.Name = .aqua) -> Offscreen {
        Offscreen(NSHostingView(rootView: view), width, height, appearance)
    }
    public static func host(_ view: NSView, width: CGFloat? = nil, height: CGFloat? = nil, _ appearance: NSAppearance.Name = .aqua) -> Offscreen {
        Offscreen(view, width, height, appearance)
    }
    private init(_ view: NSView, _ width: CGFloat?, _ height: CGFloat?, _ appearance: NSAppearance.Name) {
        _ = NSApplication.shared
        self.view = view
        window = Unseen(contentRect: CGRect(x: 0, y: 0, width: width ?? 100, height: height ?? 100), styleMask: .borderless, backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: appearance)
        window.contentView = view
        layOut(width: width, height: height)
    }
    /// 重新排版，可以顺便换宽高。
    public func layOut(width: CGFloat? = nil, height: CGFloat? = nil) {
        view.layoutSubtreeIfNeeded()
        if let width { window.setContentSize(CGSize(width: width, height: window.frame.height)); view.layoutSubtreeIfNeeded() }
        let fitting = view.fittingSize
        window.setContentSize(CGSize(width: width ?? fitting.width, height: height ?? fitting.height))
        view.layoutSubtreeIfNeeded()
    }
    public var size: CGSize { view.frame.size }

    // MARK: 找控件

    /// 旁白看得到的一个元素。
    @MainActor public struct Element {
        fileprivate let node: NSObject, home: Offscreen
        public var identifier: String? { read("accessibilityIdentifier", .identifier) as? String }
        public var role: NSAccessibility.Role? { (read("accessibilityRole", .role) as? String).map(NSAccessibility.Role.init(rawValue:)) }
        /// 旁白名；没有时是标题。
        /// SwiftUI 的 `Menu` 与带格式的按钮给的是带格式的字，只取文字。
        public var label: String? {
            [read("accessibilityLabel", .description), read("accessibilityTitle", .title)].lazy.compactMap { ($0 as? NSAttributedString)?.string ?? $0 as? String }.first { !$0.isEmpty }
        }
        public var value: Any? { read("accessibilityValue", .value) }
        public var isEnabled: Bool { node.value(forKey: "accessibilityEnabled") as? Bool ?? true }
        /// 在界面里的位置，左上角为原点。
        public var frame: CGRect {
            guard let screen = (node.value(forKey: "accessibilityFrame") as? NSValue)?.rectValue else { return .null }
            let local = home.window.convertFromScreen(screen)
            return CGRect(x: local.minX, y: home.size.height - local.maxY, width: local.width, height: local.height)
        }
        /// 像旁白那样按下。
        public func press() {
            let press = Selector(("accessibilityPerformPress"))
            guard node.responds(to: press) else { return }
            _ = unsafeBitCast(node.method(for: press), to: (@convention(c) (NSObject, Selector) -> Bool).self)(node, press)
        }
        /// 旁白「操作」菜单里的几项。
        public var actions: [NSAccessibilityCustomAction] { node.responds(to: Selector(("accessibilityCustomActions"))) ? node.value(forKey: "accessibilityCustomActions") as? [NSAccessibilityCustomAction] ?? [] : [] }
        fileprivate func read(_ name: String, _ old: NSAccessibility.Attribute) -> Any? {
            if node.responds(to: Selector(name)) { return node.perform(Selector(name))?.takeUnretainedValue() }
            let legacy = NSSelectorFromString("accessibilityAttributeValue:")
            return node.responds(to: legacy) ? node.perform(legacy, with: old.rawValue)?.takeUnretainedValue() : nil
        }
    }
    /// 从外到里、按先后排好的全部元素。
    public var elements: [Element] {
        // 没有旁白在用时 SwiftUI 不建这棵树；像旁白那样声明一声就会建。
        NSApp.accessibilitySetValue(true, forAttribute: NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface"))
        view.layoutSubtreeIfNeeded()
        func walk(_ node: NSObject, _ depth: Int) -> [Element] {
            let element = Element(node: node, home: self)
            return depth > 40 ? [] : [element] + (element.read("accessibilityChildren", .children) as? [NSObject] ?? []).flatMap { walk($0, depth + 1) }
        }
        return walk(view, 0)
    }
    /// 按辅助功能标识（`accessibilityIdentifier`）找。
    public func find(_ identifier: String) -> Element? { elements.first { $0.identifier == identifier } }
    /// 旁白依次念得到的名字，没有名字的跳过（光是一段字的，内容在 `value` 里）。断言有哪些、什么次序时用它。
    public var labels: [String] { elements.compactMap(\.label) }
    /// 按旁白名找，要整句相同。
    public func labeled(_ label: String) -> Element? { elements.first { $0.label == label } }

    /// 查漏用的全部文字，同一句只留一次：名字、内容，还有悬停说明、占位字、旁白「操作」里的几项、弹出菜单里的各项。
    /// 旁白看不到的不在里面：标了不念的，被别的名字盖住的，没打开的菜单。
    public var words: [String] {
        func inside(_ view: NSView) -> [String?] {
            var found = [view.toolTip]
            for item in (view as? NSPopUpButton)?.itemArray ?? [] { found += [item.title, item.badge?.stringValue] }
            for part in view.subviews { found += inside(part) }
            return found
        }
        func text(_ value: Any?) -> String? { (value as? NSAttributedString)?.string ?? value as? String }
        var found: [String?] = [window.title]
        for element in elements {
            found += [text(element.read("accessibilityLabel", .description)), text(element.read("accessibilityTitle", .title)), text(element.value), text(element.read("accessibilityHelp", .help)),
                      text(element.read("accessibilityPlaceholderValue", .placeholderValue))]
            found += element.actions.map(\.name)
        }
        var seen: Set<String> = []
        return (found + inside(view)).compactMap(\.self).filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    // MARK: 出图

    /// 与屏幕上有两处不同，不要拿来比：最外层是翻转坐标的视图（SwiftUI 都是）时，图层阴影会画反，朝上；转圈停在随机一格。
    public func image(on background: NSColor = .windowBackgroundColor, scale: CGFloat = 2) -> CGImage { Self.image(of: view, on: background, scale: scale) }
    /// 不在 `Offscreen` 里的视图也能画，如面板的内容。
    public static func image(of view: NSView, on background: NSColor = .windowBackgroundColor, scale: CGFloat = 2) -> CGImage {
        view.layoutSubtreeIfNeeded()
        let size = view.bounds.size
        func canvas() -> NSBitmapImageRep {
            let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(ceil(size.width * scale)), pixelsHigh: Int(ceil(size.height * scale)), bitsPerSample: 8, samplesPerPixel: 4,
                                       hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
                .retagging(with: .sRGB)!
            rep.size = size
            return rep
        }
        let front = canvas(), whole = canvas()
        view.cacheDisplay(in: view.bounds, to: front)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: whole)
        view.effectiveAppearance.performAsCurrentDrawingAppearance { background.setFill(); CGRect(origin: .zero, size: size).fill() }
        front.draw(in: CGRect(origin: .zero, size: size), from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: false, hints: nil)   // 默认会连透明处一起盖掉底色
        NSGraphicsContext.restoreGraphicsState()
        return whole.cgImage!
    }
    /// 存成 PNG，供人对照画板。
    public func save(to url: URL, on background: NSColor = .windowBackgroundColor) throws {
        try NSBitmapImageRep(cgImage: image(on: background)).representation(using: .png, properties: [:])!.write(to: url)
    }
}

/// 各语言出图：由 `Verification/Languages/shots.sh` 用环境变量打开。
/// 应用测试里有同样的一份（`AppTests/LanguageRenderTests.swift`），存出来的两种文件要一样，脚本一起读。
/// 每个测试目标把自己的界面放进一个叫「各语言出图」的套件，写法照 `LookTests/LanguageRenderTests.swift`；脚本按套件名找。
public struct Gallery: Sendable {
    static let current = Gallery(ProcessInfo.processInfo.environment)
    /// 套件的开关。拉长版还要有清单才判得了对错，没传也跳过，免得看着像通过了。
    public static var canDraw: Bool { current.map { !$0.isLong || $0.unmoved != nil } ?? false }
    let folder: URL, theme: Theme, look: NSAppearance.Name
    /// 只要这个界面和名字以「它-」开头的，nil 是全部。
    let only: String?
    /// 还没搬的目录，nil 是没有传。
    let unmoved: [String]?, isLong: Bool
    private init?(_ environment: [String: String]) {
        guard let path = environment["POPDO_SHOTS"], let theme = Theme.all.first(where: { $0.id == environment["POPDO_THEME"] }) else { return nil }
        folder = URL(filePath: path); self.theme = theme
        look = environment["POPDO_LOOK"] == "dark" ? .darkAqua : .aqua
        only = environment["POPDO_SCREEN"]; unmoved = environment["POPDO_UNMOVED"]?.split(separator: ":").map(String.init)
        isLong = environment["POPDO_LANGUAGE"] == "long"
    }

    /// 存一张图、一份文字，返回拉长版里漏了的字；这个界面的目录还没都搬完时不算，返回空的。换着主题时不能挂起，`make` 要用的先备齐。
    /// - Parameters:
    ///   - name: 前面带测试目标的名字，如「LookTests-表单」。
    ///   - sources: 界面上的字来自哪几个目录，写法与 `unmoved.txt` 的行相同。
    ///   - made: 测试自己造的字：文件名、应用名、网址、键帽。
    @MainActor public static func draw(_ name: String, from sources: [String], made: [String] = [], _ make: () throws -> Offscreen) throws -> [String] {
        guard let shots = current, shots.only.map({ name == $0 || name.hasPrefix("\($0)-") }) ?? true else { return [] }
        return try themed(shots.theme) {
            _ = NSScroller.preferredScrollerStyle   // 见 `themeFaults`
            let page = try make()
            page.window.appearance = NSAppearance(named: shots.look)
            page.layOut(width: page.size.width, height: page.size.height)
            RunLoop.current.run(until: .now + 0.03)   // 嵌在 SwiftUI 里的，深浅要晚一拍才传到
            try page.save(to: shots.folder.appending(path: "\(name).png"), on: .page)
            let words = page.words, leaks = shots.isLong ? words.filter { Self.isLeak($0, except: made) } : [], encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            try encoder.encode(["words": words, "leaks": leaks, "sources": sources]).write(to: shots.folder.appending(path: "\(name).json"))
            return sources.contains { source in (shots.unmoved ?? []).contains { source == $0 || source.hasPrefix("\($0)/") } } ? [] : leaks
        }
    }
    /// 去掉方括号里的和测试自己造的，还剩字的就是漏了。数字、标点、按键符号不算字。
    static func isLeak(_ text: String, except made: [String]) -> Bool {
        var rest = text
        while let part = rest.firstMatch(of: /［[^［］]*］/) { rest.removeSubrange(part.range) }   // 句子套着句子时从里往外去
        for one in made.sorted(by: { $0.count > $1.count }) { rest = rest.replacingOccurrences(of: one, with: "") }
        return rest.contains(where: \.isLetter)
    }
}

/// 能让窗口上屏的入口全部堵死。
private final class Unseen: NSWindow {
    override var canBecomeKey: Bool { true }
    override func makeKeyAndOrderFront(_ sender: Any?) {}
    override func orderFront(_ sender: Any?) {}
    override func orderFrontRegardless() {}
    override func orderBack(_ sender: Any?) {}
    override func setIsVisible(_ flag: Bool) {}
    override func order(_ place: NSWindow.OrderingMode, relativeTo other: Int) {}
}
