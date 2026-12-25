@testable import Contracts
import KeyDirectory
import Testing

@MainActor @Suite struct 按键与查找词 {
    private let f = KeyCombo(3)

    @Test func 带不带地球仪键算两个键() {
        #expect(Keystroke(down, globe: true) != Keystroke(down) && Keystroke(f, globe: true) != Keystroke(f))
        #expect(Set([Keystroke(f), Keystroke(f, globe: true), Keystroke(f)]).count == 2)
    }
    @Test func 地球仪键写在最前() {
        let key = Keystroke(KeyCombo(125, .control), globe: true)
        #expect(key.displayText == "🌐⌃↓" && key.spokenText == "地球仪 Control 下箭头" && Keystroke(down).displayText == "⌃↓")
        let letter = Keystroke(KeyCombo(3, .control), globe: true)
        #expect(letter.displayText == "🌐⌃" + f.keyText && letter.spokenText == "地球仪 Control " + f.keyText)
    }

    /// 字母与数字在哪个键上随这台电脑的键盘布局变，所以拿键帽上的字去查。数字取 2：捷克布局的 1 键打出「+」，会当成连接号。
    @Test func 写全了的认作恰好一个键() {
        func check(_ text: String, _ code: UInt16, _ modifiers: KeyCombo.Modifiers = [], globe: Bool = false) {
            #expect(KeyQuery(text).stroke == Keystroke(KeyCombo(code, modifiers), globe: globe), "\(text)")
        }
        let f = f.keyText, d = KeyCombo(2).keyText, s = KeyCombo(1).keyText, two = KeyCombo(19).keyText
        check("cmd \(f)", 3, .command); check("cmd f5", 96, .command)
        check("ctrl \(d)", 2, .control); check("ctrl delete", 51, .control)
        check("⌃↓", 125, .control); check("ctrl down", 125, .control)
        check("control+command+\(s)", 1, [.control, .command]); check("cmd-\(s)", 1, .command)
        check("⌘\(two)", 19, .command); check("⌘小键盘 1", 83, .command)
        check("回车键", 36); check("enter", 36); check("⌘ enter", 36, .command); check("小键盘回车", 76); check("F5", 96); check("←", 123); check("向后删除", 117)
        for text in ["fn \(f)", "globe \(f)", "地球仪 \(f)", "🌐\(f)"] { check(text, 3, globe: true) }
        check("fn ctrl down", 125, .control, globe: true); check("🌐↑", 126, globe: true)
    }
    @Test(arguments: ["", "⌃⌘", "f", "⌘ 截图", "方向键", "⌘方向键", "截图", "fn", "键"]) func 没写全(text: String) {
        #expect(KeyQuery(text).stroke == nil)
    }
    @Test func 反查只认恰好相等_筛选宽一些() {
        let query = KeyQuery("⌘" + KeyCombo(1).keyText), other = Keystroke(save)
        #expect(query.stroke != nil && query.stroke != other && query.matches(other) && query.matches(Keystroke(KeyCombo(1, .command))))
    }

    /// 例子取自快捷键页现有的用例，结果必须相同。
    @Test func 筛选与快捷键页现有的规则相同() {
        func matches(_ text: String, _ code: UInt16, _ modifiers: KeyCombo.Modifiers = []) -> Bool { KeyQuery(text).matches(Keystroke(KeyCombo(code, modifiers))) }
        let j = KeyCombo(38).keyText, both: KeyCombo.Modifiers = [.control, .command]
        for text in ["⌃⌘\(j)", "ctrl+cmd+\(j)", "control command \(j)", "cmd-ctrl-\(j)", "⌃⌘", "⌘\(j)"] { #expect(matches(text, 38, both), "\(text)") }
        #expect(!matches(j, 38) && !matches(j, 38, both) && !matches("⌥\(j)", 38, both) && !matches("", 38, both) && !matches("cmd+esc", 53))
        for text in ["回车", "回车键", "enter", "Return", "↩"] { #expect(matches(text, 36, .command) && matches(text, 36) && !matches(text, 123, both), "\(text)") }
        for text in ["cmd+回车", "⌘ enter", "command return", "⌘↩"] { #expect(matches(text, 36, .command) && !matches(text, 36), "\(text)") }
        #expect(matches("方向键", 126) && matches("方向键", 123, [.control, .option]) && matches("ctrl opt left", 123, [.control, .option]) && !matches("上箭头", 125))
        for (code, names) in [(48, ["tab", "⇥"]), (49, ["空格", "space"]), (51, ["删除", "退格", "delete", "backspace"]), (53, ["esc", "Escape", "⎋"]),
                              (116, ["page up", "上翻页"]), (83, ["小键盘 1"]), (96, ["f5"])] as [(UInt16, [String])] {
            for name in names { #expect(matches("ctrl+" + name, code, .control) && matches(name, code), "\(name)") }
        }
    }
    /// 界面换了语言，旁白念的会变，用户打的字不变。
    @Test func 旁白换了叫法_照样找得到() {
        let old = KeyCombo.spoken
        defer { KeyCombo.spoken = old }
        KeyCombo.spoken[36] = "Return Key"
        #expect(KeyCombo(36).spokenText == "Return Key")
        for text in ["回车", "回车键", "return", "↩"] { #expect(KeyQuery(text).stroke == Keystroke(KeyCombo(36)) && KeyQuery(text).matches(Keystroke(KeyCombo(36, .command))), "\(text)") }
    }
    @Test func 写了地球仪键的只筛出带它的() {
        let query = KeyQuery("fn " + f.keyText)
        #expect(query.matches(Keystroke(f, globe: true)) && query.matches(Keystroke(KeyCombo(3, .control), globe: true)))
        #expect(!query.matches(Keystroke(f)) && !query.matches(Keystroke(KeyCombo(3, .control))))
        #expect(KeyQuery("🌐").matches(Keystroke(down, globe: true)) && !KeyQuery("🌐").matches(Keystroke(down)))
        #expect(!KeyQuery(f.keyText).matches(Keystroke(f, globe: true)))
    }
}
