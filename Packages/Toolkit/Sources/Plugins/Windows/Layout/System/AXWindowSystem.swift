import ApplicationServices
import Contracts

/// 真实的窗口。只做取值与写入，规则都在 `LayoutEngine` 与 `Targeting` 里。
struct AXWindowSystem: WindowSystem {
    var isTrusted: Bool { AXIsProcessTrusted() }

    // MARK: 窗口列表，不要授权，不读标题

    func onScreen() -> [WindowInfo] {
        (CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[CFString: Any]] ?? []).compactMap(Self.info)
    }
    func info(_ window: ScreenTarget.Window) -> WindowInfo? {
        describe([window.number]).first { $0.window == window }
    }
    func existing(_ windows: Set<ScreenTarget.Window>) -> Set<ScreenTarget.Window> {
        Set(describe(windows.map(\.number)).map(\.window)).intersection(windows)
    }
    private func describe(_ numbers: [CGWindowID]) -> [WindowInfo] {
        // 这个接口要的是把编号当指针存的数组。
        var values = numbers.map { UnsafeRawPointer(bitPattern: UInt($0)) }
        guard let array = CFArrayCreate(nil, &values, values.count, nil) else { return [] }
        return (CGWindowListCreateDescriptionFromArray(array) as? [[CFString: Any]] ?? []).compactMap(Self.info)
    }
    private static func info(_ entry: [CFString: Any]) -> WindowInfo? {
        guard let number = entry[kCGWindowNumber] as? CGWindowID, let process = entry[kCGWindowOwnerPID] as? Int32,
              let bounds = entry[kCGWindowBounds] as? NSDictionary, let frame = CGRect(dictionaryRepresentation: bounds) else { return nil }
        return WindowInfo(window: .init(number: number, processID: process), frame: frame, layer: entry[kCGWindowLayer] as? Int ?? 0)
    }

    // MARK: 读

    private static let attributes = [kAXRoleAttribute, kAXSubroleAttribute, kAXModalAttribute, kAXMinimizedAttribute, "AXFullScreen", kAXPositionAttribute, kAXSizeAttribute]
    func inspect(_ window: ScreenTarget.Window, timeout: Double) throws(WindowFault) -> WindowTraits {
        let element = try element(of: window, timeout: timeout), values = try values(Self.attributes, of: element)
        guard let origin = Self.point(values[5]), let size = Self.size(values[6]) else { throw .notFound }
        return WindowTraits(role: values[0] as? String, subrole: values[1] as? String, isModal: values[2] as? Bool ?? false, isMinimized: values[3] as? Bool ?? false,
                            isFullScreen: values[4] as? Bool, canMove: try isSettable(kAXPositionAttribute, of: element), canResize: try isSettable(kAXSizeAttribute, of: element),
                            frame: CGRect(origin: origin, size: size))
    }
    private func frame(of element: AXUIElement) throws(WindowFault) -> CGRect {
        let values = try values([kAXPositionAttribute, kAXSizeAttribute], of: element)
        guard let origin = Self.point(values[0]), let size = Self.size(values[1]) else { throw .notFound }
        return CGRect(origin: origin, size: size)
    }
    private func values(_ names: [String], of element: AXUIElement) throws(WindowFault) -> [AnyObject] {
        var raw: CFArray?
        try Self.check(AXUIElementCopyMultipleAttributeValues(element, names as CFArray, [], &raw))
        guard let values = raw as? [AnyObject], values.count == names.count else { throw .notFound }
        return values
    }
    private func isSettable(_ name: String, of element: AXUIElement) throws(WindowFault) -> Bool {
        var answer = DarwinBoolean(false)
        return try Self.isSettable(AXUIElementIsAttributeSettable(element, name as CFString, &answer), answer.boolValue)
    }
    /// 超时或权限已撤销，不能据此将窗口判为固定大小；其余的错都是对方没有实现，当作不可写。
    static func isSettable(_ result: AXError, _ answer: Bool) throws(WindowFault) -> Bool {
        if result == .cannotComplete || result == .apiDisabled { try check(result) }
        return result == .success && answer
    }

    // MARK: 写

    func place(_ window: ScreenTarget.Window, _ rect: CGRect, motion: WindowMotion?, resize: Bool, stop: @Sendable () -> Bool) async throws(WindowFault) -> CGRect {
        let element = try element(of: window, timeout: 1)
        var wrote = false, fault = WindowFault.refused
        func write(_ name: String, _ value: AXValue?) throws(WindowFault) {
            guard !stop(), let value else { return }
            try Self.check(AXUIElementSetAttributeValue(element, name as CFString, value))
            wrote = true
        }
        func readBack() throws(WindowFault) -> CGRect {
            do throws(WindowFault) { return try frame(of: element) } catch { throw wrote ? .unconfirmed : error }
        }
        // 整段过渡复用同一个元素。平移不写尺寸，缩小时先腾地方，放大时先移入可用区。
        if let motion {
            do throws(WindowFault) {
                try await motion.play(to: rect, stop: stop) { (previous, next) throws(WindowFault) in
                    let changesSize = resize && previous.size != next.size
                    let growing = next.width > previous.width || next.height > previous.height
                    if changesSize && !growing { try write(kAXSizeAttribute, Self.value(next.size)) }
                    if previous.origin != next.origin { try write(kAXPositionAttribute, Self.value(next.origin)) }
                    if changesSize && growing { try write(kAXSizeAttribute, Self.value(next.size)) }
                }
            } catch {
                if error == .unresponsive { wrote = true; return try readBack() }
                if error == .untrusted { throw error }
                // 对方不接受中间尺寸，仍给它一次按原规则落位的机会。
            }
        }
        // 先缩小才放得进新位置；挪过去以后，原来被屏幕边界挡住的尺寸才写得进去。
        var steps: [(String, AXValue?)] = [(kAXPositionAttribute, Self.value(rect.origin))]
        if resize && motion?.start.size != rect.size { let size = (kAXSizeAttribute, Self.value(rect.size)); steps = [size, steps[0], size] }
        for (name, value) in steps where !stop() {
            do throws(WindowFault) { try write(name, value) } catch {
                fault = error == .notFound ? .refused : error
                // 没等到回应时对方可能已经照做了，读回来才知道；再写只会接着等。
                if error == .unresponsive { wrote = true; break }
                if error == .untrusted { break }
            }
        }
        if !wrote, !stop() { throw fault }
        return try readBack()
    }

    // MARK: 按窗口编号找元素

    /// 元素会失效，每次现找现用，不缓存。
    private func element(of window: ScreenTarget.Window, timeout: Double) throws(WindowFault) -> AXUIElement {
        guard isTrusted else { throw .untrusted }
        // 时限只设在用到的元素上：设全局值会连带影响同进程里别的用到辅助功能的功能。
        let application = AXUIElementCreateApplication(window.processID)
        AXUIElementSetMessagingTimeout(application, Float(timeout))
        var raw: CFTypeRef?
        try Self.check(AXUIElementCopyAttributeValue(application, kAXWindowsAttribute as CFString, &raw))
        let elements = raw as? [AXUIElement] ?? []
        elements.forEach { AXUIElementSetMessagingTimeout($0, Float(timeout)) }
        if let numberOf = Self.numberOf {
            for element in elements {
                var number = CGWindowID(0)
                if numberOf(element, &number) == .success, number == window.number { return element }
            }
        }
        // 问不到编号时退到「矩形完全相同的唯一一扇」；并列取主窗，还不唯一就算找不到。
        guard let listed = info(window)?.frame else { throw .notFound }
        let same = elements.filter { (try? frame(of: $0)) == listed }
        if same.count == 1 { return same[0] }
        let main = same.filter { (try? values([kAXMainAttribute], of: $0))?.first as? Bool == true }
        guard main.count == 1 else { throw .notFound }
        return main[0]
    }
    /// 由元素问窗口编号的系统函数，没有公开声明，所以运行时才找，系统哪天去掉了也只是退到按矩形找。
    private static let numberOf: (@convention(c) (AXUIElement, UnsafeMutablePointer<CGWindowID>) -> AXError)? =
        dlsym(UnsafeMutableRawPointer(bitPattern: -2), "_AXUIElementGetWindow").map { unsafeBitCast($0, to: (@convention(c) (AXUIElement, UnsafeMutablePointer<CGWindowID>) -> AXError).self) }

    // MARK: 换算

    static func check(_ error: AXError) throws(WindowFault) {
        switch error {
        case .success: return
        case .apiDisabled: throw .untrusted
        case .cannotComplete: throw .unresponsive
        default: throw .notFound
        }
    }
    static func value(_ point: CGPoint) -> AXValue? { var point = point; return AXValueCreate(.cgPoint, &point) }
    static func value(_ size: CGSize) -> AXValue? { var size = size; return AXValueCreate(.cgSize, &size) }
    static func point(_ value: AnyObject) -> CGPoint? {
        var point = CGPoint.zero
        return CFGetTypeID(value) == AXValueGetTypeID() && AXValueGetValue(value as! AXValue, .cgPoint, &point) ? point : nil
    }
    static func size(_ value: AnyObject) -> CGSize? {
        var size = CGSize.zero
        return CFGetTypeID(value) == AXValueGetTypeID() && AXValueGetValue(value as! AXValue, .cgSize, &size) ? size : nil
    }
}
