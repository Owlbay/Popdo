import AppKit
import SpeechCommon
@testable import SpeechInsert
import Testing

@Suite("插入：能不能插") struct RulesTests {
    private let record = TargetRecord(app: .editor, focus: .area())
    private func state(_ reading: Reading = .focus(.area()), front: FrontApp? = .editor, trusted: Bool = true, secure: Bool = false, keys: Bool = true) -> TargetState {
        TargetState(isTrusted: trusted, front: front, reading: reading, isSecure: secure, canPostKeys: keys)
    }
    private func block(_ record: TargetRecord, _ state: TargetState) -> InsertionBlock? {
        if case .blocked(let why) = InsertionRules.judge(record, state) { why } else { nil }
    }

    @Test("目标没变就能插，能直接改选中文字时不发按键") func open() {
        #expect(InsertionRules.judge(record, state()) == .open(.selectedText, ElementRef("正文"), Caret(location: 3, count: 10)))
        #expect(InsertionRules.judge(record, state(.focus(.area(direct: false)))) == .open(.keys, ElementRef("正文"), Caret(location: 3, count: 10)))
        for role in ["AXTextField", "AXComboBox"] { #expect(block(TargetRecord(app: .editor, focus: .area(role: role)), state(.focus(.area(role: role)))) == nil) }
    }
    @Test("应用、窗口、控件或光标变了") func changed() {
        #expect(block(record, state(front: FrontApp(pid: 7))) == .changed && block(record, state(front: nil)) == .changed)
        #expect(block(record, state(.focus(.area(window: "另一扇")))) == .changed)
        #expect(block(record, state(.focus(.area(control: "标题")))) == .changed)
        #expect(block(record, state(.focus(.area(control: nil)))) == .changed)
        #expect(block(record, state(.focus(.area(4)))) == .changed)
        #expect(block(TargetRecord(app: .editor, focus: .area(), isSpent: true), state()) == .changed)
    }
    @Test("密码框：看子角色、此刻的安全输入，也看记目标时的安全输入") func secure() {
        let field = Focus.area(role: "AXTextField", subrole: "AXSecureTextField")
        #expect(block(TargetRecord(app: .editor, focus: field), state(.focus(field))) == .secure)
        #expect(block(record, state(secure: true)) == .secure)
        #expect(block(TargetRecord(app: .editor, focus: .area(), isSecure: true), state()) == .secure)
        #expect(block(TargetRecord(app: .editor, focus: .area(role: "AXTextField")), state(.focus(field))) == .secure)
    }
    @Test("终端不论控件长什么样都不插", arguments: InsertionRules.terminals) func terminal(_ id: String) {
        let app = FrontApp(pid: 9, bundleID: id, name: "终端")
        #expect(block(TargetRecord(app: app, focus: .area()), state(front: app)) == .terminal)
        #expect(block(TargetRecord(app: app), state(.unreadable, front: app)) == .terminal)
        // 选着字也只说终端，免得让人以为取消选中就能插。
        #expect(block(TargetRecord(app: app, focus: .area(3, 2)), state(.focus(.area(3, 2)), front: app)) == .terminal)
    }
    @Test("有选中的文字") func selection() {
        #expect(block(TargetRecord(app: .editor, focus: .area(3, 2)), state(.focus(.area(3, 2)))) == .hasSelection)
        #expect(block(record, state(.focus(.area(3, 1)))) == .hasSelection)
    }
    @Test("目标不明") func notFound() {
        var blind = Focus.area()
        blind.caret = nil
        #expect(block(TargetRecord(app: nil), state()) == .notFound)
        #expect(block(TargetRecord(app: .editor), state()) == .notFound)
        #expect(block(TargetRecord(app: .editor, focus: .area(control: nil)), state()) == .notFound)
        #expect(block(TargetRecord(app: .editor, focus: blind), state()) == .notFound)
        #expect(block(record, state(.focus(blind))) == .notFound)
        #expect(block(record, state(.unreadable)) == .notFound)   // 没应答不等于变了
        #expect(block(TargetRecord(app: .editor, focus: .area(role: "AXGroup")), state(.focus(.area(role: "AXGroup")))) == .notFound)
        var own = FrontApp.editor
        own.isSelf = true
        #expect(block(TargetRecord(app: own, focus: .area()), state(front: own)) == .notFound)
    }
    @Test("两条路都走不通：没有发按键的权限，或内容是只读的") func noRoute() {
        #expect(block(record, state(.focus(.area(direct: false)), keys: false)) == .notFound)
        #expect(block(record, state(.focus(.area(direct: false, editable: false)))) == .notFound)
    }
    @Test("没有辅助功能权限排在最前") func permission() {
        #expect(block(TargetRecord(app: .editor, isSecure: true, isSpent: true), state(.unreadable, front: nil, trusted: false)) == .needsPermission)
    }

    // MARK: 写

    @Test("光标与全文长度都对得上才算写进去") func written() {
        let old = Caret(location: 3, count: 10)
        #expect(InsertionRules.isWritten("三点😀", from: old, to: Caret(location: 7, count: 14)))
        #expect(InsertionRules.isWritten("三点", from: Caret(location: 3), to: Caret(location: 5, count: 9)))
        for new in [old, Caret(location: 4, count: 11), Caret(location: 5, count: 10), Caret(location: 5, length: 1, count: 12), Caret(location: 3, length: 2, count: 12)] {
            #expect(!InsertionRules.isWritten("三点", from: old, to: new))
        }
    }
    @Test("换行、制表符与别的控制字符都变成空格") func plain() {
        #expect(InsertionRules.plain("甲\n乙\r\n丙\t丁\u{2028}戊\u{3}己\n") == "甲 乙 丙 丁 戊 己")
        #expect(InsertionRules.plain("\n\r\t") == "" && InsertionRules.plain("a b 👨‍👩‍👧") == "a b 👨‍👩‍👧")
    }
    @Test("按字素切成每段至多 20 个单元，拼起来一字不差") func pieces() {
        let text = String(repeating: "a", count: 19) + "👨‍👩‍👧" + String(repeating: "交付", count: 20) + "e" + String(repeating: "\u{301}", count: 50)
        let pieces = InsertionRules.pieces(text)
        #expect(pieces.joined() == text && pieces.allSatisfy { (1...20).contains($0.utf16.count) })
        #expect(pieces[0].count == 19 && pieces[1].hasPrefix("👨‍👩‍👧"))
        #expect(InsertionRules.pieces("") == [])
    }
    @Test("每段按下、抬起各一次，不带修饰键，不是回车") func keys() throws {
        let events = SystemTextTargetProbe.keys("三点😀")   // 只造出来看，不发送
        #expect(events.map(\.type) == [.keyDown, .keyUp])
        for event in events {
            var units = [UniChar](repeating: 0, count: 32), count = 0
            event.keyboardGetUnicodeString(maxStringLength: 32, actualStringLength: &count, unicodeString: &units)
            #expect(String(decoding: units.prefix(count), as: UTF16.self) == "三点😀")
            #expect(event.flags.isDisjoint(with: [.maskCommand, .maskControl, .maskAlternate, .maskShift]) && event.getIntegerValueField(.keyboardEventKeycode) == 0)
        }
    }
}
