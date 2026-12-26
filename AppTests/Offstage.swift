import AppKit
import LoginItem
import SwiftUI

/// 应用测试连不到 ToolkitTestSupport，这里只留用得上的两样：从不上屏的窗口，与登录项的替身。
@MainActor final class Offstage {
    let window: NSWindow, view: NSView
    init(_ content: some View, width: CGFloat, height: CGFloat? = nil, _ look: NSAppearance.Name = .aqua) {
        let host = NSHostingView(rootView: content)
        view = host
        window = Unseen(contentRect: CGRect(x: 0, y: 0, width: width, height: height ?? 100), styleMask: .borderless, backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: look)
        window.contentView = view
        view.layoutSubtreeIfNeeded()
        if height == nil { window.setContentSize(CGSize(width: width, height: view.fittingSize.height)); view.layoutSubtreeIfNeeded() }
    }

    /// 别处已经造好的窗口。
    init(_ window: NSWindow) { self.window = window; view = window.contentView! }

    @MainActor struct Element {
        fileprivate let node: NSObject, home: Offstage
        var role: String? { read("accessibilityRole", .role) as? String }
        var label: String? {
            [read("accessibilityLabel", .description), read("accessibilityTitle", .title)].lazy.compactMap { ($0 as? NSAttributedString)?.string ?? $0 as? String }.first { !$0.isEmpty }
        }
        var value: Any? { read("accessibilityValue", .value) }
        /// 悬停文字，旁白当说明念。
        var help: String? { read("accessibilityHelp", .help) as? String }
        /// 按不按得动。
        var isEnabled: Bool {
            node.responds(to: Selector(("isAccessibilityEnabled"))) ? node.value(forKey: "accessibilityEnabled") as? Bool ?? false : (read("accessibilityEnabled", .enabled) as? Bool ?? false)
        }
        /// 标成了选中，旁白会念。
        var isSelected: Bool {
            node.responds(to: Selector(("isAccessibilitySelected"))) ? node.value(forKey: "accessibilitySelected") as? Bool ?? false : (read("accessibilitySelected", .selected) as? Bool ?? false)
        }
        /// 左上角为原点。
        var frame: CGRect {
            guard let screen = (node.value(forKey: "accessibilityFrame") as? NSValue)?.rectValue else { return .null }
            let local = home.window.convertFromScreen(screen)
            return CGRect(x: local.minX, y: home.view.frame.height - local.maxY, width: local.width, height: local.height)
        }
        func press() {
            let press = Selector(("accessibilityPerformPress"))
            guard node.responds(to: press) else { return }
            _ = unsafeBitCast(node.method(for: press), to: (@convention(c) (NSObject, Selector) -> Bool).self)(node, press)
        }
        /// 旁白「操作」菜单里的几项。
        var actions: [NSAccessibilityCustomAction] { node.responds(to: Selector(("accessibilityCustomActions"))) ? node.value(forKey: "accessibilityCustomActions") as? [NSAccessibilityCustomAction] ?? [] : [] }
        fileprivate func read(_ name: String, _ old: NSAccessibility.Attribute) -> Any? {
            if node.responds(to: Selector(name)) { return node.perform(Selector(name))?.takeUnretainedValue() }
            let legacy = NSSelectorFromString("accessibilityAttributeValue:")
            return node.responds(to: legacy) ? node.perform(legacy, with: old.rawValue)?.takeUnretainedValue() : nil
        }
    }
    var elements: [Element] {
        NSApp.accessibilitySetValue(true, forAttribute: NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface"))   // 不声明一声 SwiftUI 不建这棵树
        view.layoutSubtreeIfNeeded()
        func walk(_ node: NSObject, _ depth: Int) -> [Element] {
            let element = Element(node: node, home: self)
            return depth > 40 ? [] : [element] + (element.read("accessibilityChildren", .children) as? [NSObject] ?? []).flatMap { walk($0, depth + 1) }
        }
        return walk(view, 0)
    }
    /// 名字与单独的一段字，按先后。
    var texts: [String] { elements.flatMap { [$0.label, $0.value as? String] }.compactMap(\.self).filter { !$0.isEmpty } }
    /// 查漏用的全部文字，同一句只留一次：除了 `texts`，还有悬停说明、占位字、旁白「操作」里的几项、弹出菜单里的各项。
    /// 旁白看不到的不在里面：标了不念的，被别的名字盖住的，没打开的菜单。
    var words: [String] { words(of: elements) }
    /// 同上，去掉系统查找框自带的「搜索」「关闭」两个按钮：名字由系统给，取不了字。按元素去掉而不按字，别处写死的「搜索」才留得下来。
    var ownWords: [String] { words(of: elements.filter { !Self.isSystemButton($0) }) }
    /// 产品给它另起了名字的不算。
    private static func isSystemButton(_ element: Element) -> Bool {
        guard element.role == NSAccessibility.Role.button.rawValue, element.read("accessibilityParent", .parent) is NSSearchFieldCell, let plain = NSSearchField().cell as? NSSearchFieldCell else { return false }
        return [plain.searchButtonCell, plain.cancelButtonCell].contains { $0?.accessibilityLabel() == element.label }
    }
    private func words(of elements: [Element]) -> [String] {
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
    func labeled(_ label: String) -> Element? { elements.first { $0.label == label } }

    private final class Unseen: NSWindow {
        override var canBecomeKey: Bool { true }
        override func makeKeyAndOrderFront(_ sender: Any?) {}
        override func orderFront(_ sender: Any?) {}
        override func orderFrontRegardless() {}
        override func setIsVisible(_ flag: Bool) {}
        override func order(_ place: NSWindow.OrderingMode, relativeTo other: Int) {}
    }
}

/// 登录项的替身，绝不碰真的。直接改 `status` 即模拟用户在系统设置里改了。
@MainActor final class LoginDesk: LoginItem {
    var isSupported = true, status = LoginItemStatus.off
    /// 下一次开会怎样：nil 成功；`.denied` 时状态停在 `refused`。
    var refusal: LoginItemError?, refused = LoginItemStatus.off
    private(set) var requests: [Bool] = [], opened = 0
    func setEnabled(_ on: Bool) throws(LoginItemError) {
        requests.append(on)
        if let refusal { if refusal == .denied { status = refused }; throw refusal }
        status = on ? .on : .off
    }
    func openSystemSettings() { opened += 1 }
}
