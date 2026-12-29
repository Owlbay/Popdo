import ApplicationServices

/// 真实的菜单。只做取值，规则都在 `SystemMenuKeys` 与 `MenuKey` 里。
struct AccessibilityMenus: MenuTree {
    var isAllowed: Bool { AXIsProcessTrusted() }

    func menuBar(of pid: pid_t, timeout: Duration) throws(MenuFailure) -> AXUIElement {
        let application = AXUIElementCreateApplication(pid)
        limit(application, to: timeout)
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(application, kAXMenuBarAttribute as CFString, &value) == .success,
              let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { throw MenuFailure() }
        return value as! AXUIElement
    }

    private static let attributes = [kAXTitleAttribute, kAXMenuItemCmdCharAttribute, kAXMenuItemCmdVirtualKeyAttribute,
                                     kAXMenuItemCmdGlyphAttribute, kAXMenuItemCmdModifiersAttribute, kAXChildrenAttribute,
                                     kAXEnabledAttribute]
    func read(_ element: AXUIElement, timeout: Duration) throws(MenuFailure) -> MenuNode<AXUIElement> {
        limit(element, to: timeout)
        var raw: CFArray?
        guard AXUIElementCopyMultipleAttributeValues(element, Self.attributes as CFArray, [], &raw) == .success,
              let values = raw as? [AnyObject], values.count == Self.attributes.count,
              // 没有某一项时那一格是「不支持」，照常当作没有；没等到回应才算没读出来。
              !values.contains(where: Self.isUnanswered) else { throw MenuFailure() }
        return MenuNode(title: values[0] as? String, character: values[1] as? String, keyCode: values[2] as? Int, glyph: values[3] as? Int,
                        modifiers: values[4] as? Int, isEnabled: values[6] as? Bool, children: values[5] as? [AXUIElement] ?? [])
    }

    /// 只对这一个引用有效，所以每个元素读之前都要设。传 0 会变回系统默认的好几秒，调用方保证大于零。
    private func limit(_ element: AXUIElement, to timeout: Duration) {
        AXUIElementSetMessagingTimeout(element, Float(timeout / .seconds(1)))
    }
    private static func isUnanswered(_ value: AnyObject) -> Bool {
        guard CFGetTypeID(value) == AXValueGetTypeID() else { return false }
        var error = AXError.success
        return AXValueGetValue(value as! AXValue, .axError, &error) && error == .cannotComplete
    }
}
