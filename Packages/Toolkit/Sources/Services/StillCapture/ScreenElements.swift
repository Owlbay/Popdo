import ApplicationServices
import Contracts

/// 指针下的按钮、列表、面板各占多大。靠辅助功能读取：已经授权才读，从不为此申请；
/// 只问位置、大小与角色，不读标题和内容。
public enum ScreenElements {
    /// 单次问话与整次查询各最多等这么久。指针一动就要问一次，对方卡住时宁可只认窗口。
    private static let callLimit = Duration.milliseconds(100), budget = Duration.milliseconds(200)
    /// 网页的层级可以很深，再往外的区域早已和窗口差不多大。
    private static let depth = 40

    /// 由内到外，不含窗口自己。没有授权、对方不应答或那里没有控件时为空。
    /// - Parameter point: 该屏像素坐标，左上原点；返回的矩形也是。
    @concurrent public static func frames(at point: CGPoint, of window: ScreenTarget.Window, on display: ScreenTarget.Display) async -> [CGRect] {
        guard display.scale > 0, AXIsProcessTrusted() else { return [] }
        let end = ContinuousClock.now + budget, origin = CGDisplayBounds(display.id).origin
        // 直接问那个应用，不问整个系统：选区层正盖在最上面，问系统只会问到自己。
        let application = AXUIElementCreateApplication(window.processID)
        AXUIElementSetMessagingTimeout(application, seconds(callLimit))
        var hit: AXUIElement?
        guard AXUIElementCopyElementAtPosition(application, Float(origin.x + point.x / display.scale), Float(origin.y + point.y / display.scale), &hit) == .success else { return [] }

        var found: [CGRect] = [], next = hit
        for _ in 0..<depth {
            let left = end - .now
            guard let element = next, !Task.isCancelled, left > .zero else { break }
            AXUIElementSetMessagingTimeout(element, seconds(min(left, callLimit)))
            guard let node = read(element), node.role != kAXWindowRole, node.role != kAXApplicationRole else { break }
            if let frame = node.frame {
                found.append(frame.offsetBy(dx: -origin.x, dy: -origin.y).applying(CGAffineTransform(scaleX: display.scale, y: display.scale)))
            }
            next = node.parent
        }
        return found
    }

    private static let attributes = [kAXRoleAttribute, kAXPositionAttribute, kAXSizeAttribute, kAXParentAttribute]
    private static func read(_ element: AXUIElement) -> (role: String?, frame: CGRect?, parent: AXUIElement?)? {
        var raw: CFArray?
        guard AXUIElementCopyMultipleAttributeValues(element, attributes as CFArray, [], &raw) == .success,
              let values = raw as? [AnyObject], values.count == attributes.count else { return nil }
        // 没有某一项时那一格装的是错误码，类型对不上，自然当作没有。
        var origin = CGPoint.zero, size = CGSize.zero
        let hasFrame = value(values[1], .cgPoint, &origin) && value(values[2], .cgSize, &size)
        let parent = CFGetTypeID(values[3]) == AXUIElementGetTypeID() ? (values[3] as! AXUIElement) : nil
        return (values[0] as? String, hasFrame ? CGRect(origin: origin, size: size) : nil, parent)
    }
    private static func value(_ raw: AnyObject, _ type: AXValueType, _ result: UnsafeMutableRawPointer) -> Bool {
        guard CFGetTypeID(raw) == AXValueGetTypeID() else { return false }
        return AXValueGetValue(raw as! AXValue, type, result)
    }
    private static func seconds(_ duration: Duration) -> Float { Float(duration / .seconds(1)) }
}
