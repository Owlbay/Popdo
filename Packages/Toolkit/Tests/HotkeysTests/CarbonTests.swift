import Carbon.HIToolbox
import Contracts
import Foundation
@testable import Hotkeys
import Testing

/// 真的向系统注册，选几乎没人会用的组合，测完即撤。没有真实按键：按下与松开由测试发出系统同款事件，走同一个处理器。
@MainActor @Suite(.serialized) struct 系统注册 {
    let keys = CarbonHotkeys()
    /// 四个修饰键加 F13–F20。并行跑测试的别的工作区可能占着其中几个，挑没被占的。
    func register(_ handler: @escaping @MainActor (Bool) -> Void) throws -> KeyCombo {
        for code: UInt16 in [105, 107, 113, 106, 64, 79, 80, 90].shuffled() {
            let combo = KeyCombo(code, [.control, .option, .shift, .command])
            if (try? keys.register(combo, handler: handler)) != nil { return combo }
        }
        throw HotkeyRejection.occupied
    }
    func send(_ kind: Int, id: UInt32) -> OSStatus {
        var event: EventRef?, key = EventHotKeyID(signature: 0x4D54_4B54, id: id)
        CreateEvent(nil, OSType(kEventClassKeyboard), UInt32(kind), 0, 0, &event)
        SetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), MemoryLayout<EventHotKeyID>.size, &key)
        defer { ReleaseEvent(event) }
        return SendEventToEventTarget(event, GetApplicationEventTarget())
    }

    @Test func 注册_重复被拒_按下松开各送一次_注销后不再送() throws {
        var events: [Bool] = []
        let combo = try register { events.append($0) }
        #expect(throws: HotkeyRejection.occupied) { try keys.register(combo) { _ in } }
        let id = try #require(keys.id(of: combo))
        #expect(send(kEventHotKeyPressed, id: id) == noErr && send(kEventHotKeyReleased, id: id) == noErr && events == [true, false])
        #expect(send(kEventHotKeyPressed, id: id + 100) != noErr && events.count == 2)                 // 不是自己的编号
        keys.unregister(combo)
        #expect(!keys.isListening && send(kEventHotKeyPressed, id: id) != noErr && events.count == 2)
        try keys.register(combo) { _ in }                                                              // 放开了就能再注册
        #expect(keys.id(of: combo) != id)
        keys.unregister(combo)
        #expect(!keys.isListening)
    }

    /// 另一个进程里的占用者。返回系统给它的结果，以及让它退出的办法。
    func hold(_ code: UInt16) throws -> (status: Int?, quit: () -> Void) {
        final class Marker {}
        let process = Process(), input = Pipe(), output = Pipe()
        process.executableURL = Bundle(for: Marker.self).bundleURL.deletingLastPathComponent().appending(path: "HotkeyHolder")
        process.arguments = [String(code)]; process.standardInput = input; process.standardOutput = output
        try process.run()
        let reply = String(decoding: output.fileHandleForReading.availableData, as: UTF8.self)
        return (Int(reply.trimmingCharacters(in: .whitespacesAndNewlines)), { try? input.fileHandleForWriting.close(); process.waitUntilExit() })
    }
    /// 同一进程重复注册不论是否独占都会被拒，只有跨进程才看得出独占有没有生效。
    @Test func 与别的进程互相独占_任一方放开后另一方可用() throws {
        let combo = try register { _ in }
        defer { keys.unregister(combo) }
        let refused = try hold(combo.keyCode); refused.quit()
        #expect(refused.status == eventHotKeyExistsErr)                                               // 我们占着，别人拿不到
        keys.unregister(combo)
        let holder = try hold(combo.keyCode); defer { holder.quit() }
        #expect(holder.status == Int(noErr))                                                          // 我们还在运行，放开了别人就能用
        #expect(throws: HotkeyRejection.occupied) { try keys.register(combo) { _ in } }
        #expect(!keys.isListening)
        holder.quit()
        try keys.register(combo) { _ in }
    }

    @Test func 系统热键的解析_地球仪组合不算占用() {
        #expect(KeyCombo.Modifiers(carbon: cmdKey | shiftKey) == [.command, .shift] && KeyCombo.Modifiers([.control, .option]).carbon == UInt32(controlKey | optionKey))
        #expect(KeyCombo.carriesFunctionFlag(123) && KeyCombo.carriesFunctionFlag(99) && !KeyCombo.carriesFunctionFlag(8) && !KeyCombo.carriesFunctionFlag(49))
        func entry(_ code: Int, _ modifiers: Int, _ isEnabled: Bool = true) -> [String: Any] {
            [kHISymbolicHotKeyCode: code, kHISymbolicHotKeyModifiers: modifiers, kHISymbolicHotKeyEnabled: isEnabled]
        }
        let globe = 0x20000
        #expect(CarbonHotkeys.combos(in: [entry(49, cmdKey), entry(8, globe | controlKey), entry(123, globe | controlKey), entry(2, cmdKey, false), entry(0xFFFF, 0)])
            == [KeyCombo(49, .command), KeyCombo(123, .control)])                                     // ⌃C 没被占；停用的、没设键的都不算
        // 方向键分不清带不带地球仪键：⌃、⌃⇧ 是调度中心的，其余放行，包括窗口布局要用的 ⌃⌥⇧←。没带标记的不含糊，照拦。
        let hyper = controlKey | optionKey | shiftKey
        #expect(CarbonHotkeys.combos(in: [entry(126, globe | controlKey | shiftKey), entry(123, globe | hyper), entry(124, globe | hyper), entry(123, globe | optionKey),
                                          entry(125, optionKey), entry(103, globe | hyper)])
            == [KeyCombo(126, [.control, .shift]), KeyCombo(125, .option), KeyCombo(103, [.control, .option, .shift])])
        #expect(!keys.reserved.isEmpty)                                                               // 真实系统读得到
    }
}
