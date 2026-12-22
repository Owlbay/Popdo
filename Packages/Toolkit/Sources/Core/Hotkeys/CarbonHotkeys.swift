import Carbon.HIToolbox
import Contracts
import Foundation

/// Carbon 实现，不需要任何系统授权。回调在主线程事件循环中到达。
@MainActor public final class CarbonHotkeys: HotkeyRegistrar {
    private static let signature: OSType = 0x4D54_4B54 // 'MTKT'
    private struct Entry { let id: UInt32; let reference: EventHotKeyRef; let handler: @MainActor (Bool) -> Void }
    private var entries: [KeyCombo: Entry] = [:]
    /// 只增不复用，注销后迟到的事件找不到处理者。
    private var nextID: UInt32 = 0
    private var eventHandler: EventHandlerRef?
    public init() {}

    public var reserved: Set<KeyCombo> {
        var raw: Unmanaged<CFArray>?
        guard CopySymbolicHotKeys(&raw) == noErr, let list = raw?.takeRetainedValue() as? [[String: Any]] else { return [] }
        return Self.combos(in: list)
    }
    static func combos(in list: [[String: Any]]) -> Set<KeyCombo> {
        Set(list.compactMap { item in
            guard item[kHISymbolicHotKeyEnabled] as? Bool == true, let code = item[kHISymbolicHotKeyCode] as? Int,
                  let modifiers = item[kHISymbolicHotKeyModifiers] as? Int, (0..<0xFFFF).contains(code) else { return nil }
            let combo = KeyCombo(UInt16(code), KeyCombo.Modifiers(carbon: modifiers))
            guard modifiers & globe != 0 else { return combo }
            // 「地球仪键加 ⌃C」这类与 ⌃C 是两个组合，不能算占用；功能键则本来就带这个标记。
            guard KeyCombo.carriesFunctionFlag(combo.keyCode) else { return nil }
            // 方向键也本来就带，但系统的窗口排列用的是「地球仪键加方向键」，在表里与不加的一模一样。
            // 分不清时不拦，只认一直由调度中心使用的 ⌃ 与 ⌃⇧ 两组。
            return !arrows.contains(code) || [[.control], [.control, .shift]].contains(combo.modifiers) ? combo : nil
        })
    }
    private static let arrows = [kVK_LeftArrow, kVK_RightArrow, kVK_UpArrow, kVK_DownArrow]
    /// Events.h 的 kEventKeyModifierFnMask。
    private static let globe = 1 << 17

    public func register(_ combo: KeyCombo, handler: @escaping @MainActor (Bool) -> Void) throws(HotkeyRejection) {
        guard entries[combo] == nil else { throw .occupied }
        try installIfNeeded()
        nextID += 1
        var reference: EventHotKeyRef?
        // 必须独占：实测非独占注册从不报冲突。独占也只查得出对方同样独占的情况。
        let status = RegisterEventHotKey(UInt32(combo.keyCode), combo.modifiers.carbon,
                                         EventHotKeyID(signature: Self.signature, id: nextID),
                                         GetApplicationEventTarget(), OptionBits(kEventHotKeyExclusive), &reference)
        guard status == noErr, let reference else {
            removeHandlerIfIdle()
            throw status == OSStatus(eventHotKeyExistsErr) ? .occupied : .system(status)
        }
        entries[combo] = Entry(id: nextID, reference: reference, handler: handler)
    }
    public func unregister(_ combo: KeyCombo) {
        guard let entry = entries.removeValue(forKey: combo) else { return }
        UnregisterEventHotKey(entry.reference)
        removeHandlerIfIdle()
    }

    /// 供测试核对。
    var isListening: Bool { eventHandler != nil }
    func id(of combo: KeyCombo) -> UInt32? { entries[combo]?.id }

    /// 全部注销后连事件处理器一起移除，空闲时零监听。
    private func removeHandlerIfIdle() {
        guard entries.isEmpty, let installed = eventHandler else { return }
        RemoveEventHandler(installed)
        eventHandler = nil
        Unmanaged.passUnretained(self).release()
    }
    private func installIfNeeded() throws(HotkeyRejection) {
        guard eventHandler == nil else { return }
        let types = [kEventHotKeyPressed, kEventHotKeyReleased].map {
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32($0))
        }
        let status = InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
            guard let event, let context else { return OSStatus(eventNotHandledErr) }
            var id = EventHotKeyID()
            let status = GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                           nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
            guard status == noErr else { return status }
            let down = GetEventKind(event) == UInt32(kEventHotKeyPressed), number = id.id
            let owner = Unmanaged<CarbonHotkeys>.fromOpaque(context).takeUnretainedValue()
            return MainActor.assumeIsolated {
                guard let entry = owner.entries.values.first(where: { $0.id == number }) else { return OSStatus(eventNotHandledErr) }
                entry.handler(down)
                return noErr
            }
        }, types.count, types, Unmanaged.passUnretained(self).toOpaque(), &eventHandler)
        guard status == noErr else { throw .system(status) }
        // 装着处理器期间由系统这一侧持有自己，迟到的事件不会落到已释放的对象上。
        _ = Unmanaged.passRetained(self)
    }
}

extension KeyCombo.Modifiers {
    private static let table: [(Self, Int)] = [(.command, cmdKey), (.option, optionKey), (.control, controlKey), (.shift, shiftKey)]
    var carbon: UInt32 { UInt32(Self.table.reduce(0) { contains($1.0) ? $0 | $1.1 : $0 }) }
    init(carbon: Int) { self = Self.table.reduce(into: []) { if carbon & $1.1 != 0 { $0.insert($1.0) } } }
}
