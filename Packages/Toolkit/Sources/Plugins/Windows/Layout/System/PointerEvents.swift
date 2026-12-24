import AppKit
import Contracts

/// 别的应用收到的鼠标与按键。发给本应用自己的不会送到这里，所以拖贴图、在截图选区里拖动都不算。
struct PointerEvent: Equatable, Sendable {
    enum Kind: Sendable, CaseIterable {
        case pressed, dragged, released
        /// 修饰键按下或松开。
        case modifiers
        case escape
    }
    var kind: Kind
    /// CG 全局坐标。
    var point: CGPoint
    var modifiers: KeyCombo.Modifiers = []
}

/// 只能旁听，拦不住也改不了；凭据结束即不再收。
@MainActor protocol PointerEvents {
    func watch(_ kinds: Set<PointerEvent.Kind>, _ body: @escaping @MainActor (PointerEvent) -> Void) -> Subscription
}

@MainActor struct SystemPointer: PointerEvents {
    func watch(_ kinds: Set<PointerEvent.Kind>, _ body: @escaping @MainActor (PointerEvent) -> Void) -> Subscription {
        let mask = kinds.reduce(into: NSEvent.EventTypeMask()) { $0.formUnion(Self.mask(of: $1)) }
        nonisolated(unsafe) let monitor = NSEvent.addGlobalMonitorForEvents(matching: mask) { event in
            MainActor.assumeIsolated { if let kind = Self.kind(of: event) { body(PointerEvent(kind: kind, point: Self.point(of: event), modifiers: Self.modifiers(event.modifierFlags))) } }
        }
        return Subscription { if let monitor { NSEvent.removeMonitor(monitor) } }
    }
    private static func mask(of kind: PointerEvent.Kind) -> NSEvent.EventTypeMask {
        switch kind {
        case .pressed: .leftMouseDown
        case .dragged: .leftMouseDragged
        case .released: .leftMouseUp
        case .modifiers: .flagsChanged
        case .escape: .keyDown
        }
    }
    static func kind(of event: NSEvent) -> PointerEvent.Kind? {
        switch event.type {
        case .leftMouseDown: .pressed
        case .leftMouseDragged: .dragged
        case .leftMouseUp: .released
        case .flagsChanged: .modifiers
        case .keyDown where event.keyCode == 0x35: .escape   // 别的键一概不看
        default: nil
        }
    }
    /// 用事件发生时的位置：松手后指针可能已经又挪了。
    private static func point(of event: NSEvent) -> CGPoint { (event.cgEvent ?? CGEvent(source: nil))?.location ?? .zero }
    static func modifiers(_ flags: NSEvent.ModifierFlags) -> KeyCombo.Modifiers {
        let pairs: [(NSEvent.ModifierFlags, KeyCombo.Modifiers)] = [(.command, .command), (.option, .option), (.control, .control), (.shift, .shift)]
        return pairs.reduce(into: []) { if flags.contains($1.0) { $0.insert($1.1) } }
    }
}
