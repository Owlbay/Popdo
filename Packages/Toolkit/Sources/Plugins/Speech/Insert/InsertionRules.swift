import Foundation
import SpeechCommon

struct FrontApp: Sendable, Equatable {
    var pid: pid_t, bundleID: String? = nil, name: String? = nil
    /// 就是本应用。
    var isSelf = false
}
/// 别的应用里的一扇窗口或一个控件，只用来比是不是同一个。系统的引用不可变，可以跨线程。
struct ElementRef: @unchecked Sendable, Equatable {
    let raw: CFTypeRef
    static func == (a: Self, b: Self) -> Bool { CFEqual(a.raw, b.raw) }
}
/// 选区与全文长度，都按 UTF-16 计。不含内容。
struct Caret: Sendable, Equatable { var location: Int, length = 0, count: Int? = nil }

/// 一个应用里正在输入的地方。读不到的留空。
struct Focus: Sendable, Equatable {
    var window: ElementRef? = nil, control: ElementRef? = nil
    var role: String? = nil, subrole: String? = nil
    var caret: Caret? = nil
    /// 能直接改选中文字。
    var takesSelectedText = false
    /// 内容能改；只读的文本区也是文本区，靠它分开。
    var takesValue = false
}
enum Reading: Sendable, Equatable {
    case focus(Focus)
    /// 没有应答，不等于焦点变了。
    case unreadable
}

/// 开始听写时记下的目标。
struct TargetRecord {
    var app: FrontApp? = nil, focus: Focus? = nil
    /// 当时安全输入开着。结果面板一拿到键盘，密码框就会把它关掉，所以要在那之前记。
    var isSecure = false
    /// 变过，或已经写过一次。不再恢复。
    var isSpent = false
}
/// 此刻的情况。
struct TargetState {
    var isTrusted = true, front: FrontApp? = nil, reading = Reading.unreadable, isSecure = false, canPostKeys = false
}

enum InsertionRoute: Equatable { case selectedText, keys }
enum Verdict: Equatable {
    case blocked(InsertionBlock)
    case open(InsertionRoute, ElementRef, Caret)
}

/// 能不能插、走哪条路、怎样算写进去了。
enum InsertionRules {
    static let terminals: Set<String> = [
        "com.apple.Terminal", "com.googlecode.iterm2", "dev.warp.Warp-Stable", "net.kovidgoyal.kitty", "com.mitchellh.ghostty",
        "org.alacritty", "io.alacritty", "co.zeit.hyper", "com.github.wez.wezterm",
    ]
    private static let roles: Set<String> = ["AXTextField", "AXTextArea", "AXComboBox"]
    private static let secureField = "AXSecureTextField"

    /// 从上到下，命中即返回。
    static func judge(_ record: TargetRecord, _ now: TargetState) -> Verdict {
        if !now.isTrusted { return .blocked(.needsPermission) }
        if record.isSpent { return .blocked(.changed) }
        guard let app = record.app else { return .blocked(.notFound) }
        if now.front?.pid != app.pid { return .blocked(.changed) }
        let old = record.focus
        var focus: Focus?
        if case .focus(let read) = now.reading { focus = read }
        if let old, let focus {
            // 当时就没读到的比不出变化，留到后面算「没找到」。
            if old.window != nil, old.window != focus.window { return .blocked(.changed) }
            if old.control != nil, old.control != focus.control { return .blocked(.changed) }
            if let before = old.caret, let after = focus.caret, before.location != after.location { return .blocked(.changed) }
        }
        if record.isSecure || now.isSecure || old?.subrole == secureField || focus?.subrole == secureField { return .blocked(.secure) }
        if let id = app.bundleID, terminals.contains(id) { return .blocked(.terminal) }
        if let caret = focus?.caret, caret.length > 0 { return .blocked(.hasSelection) }
        guard !app.isSelf, old?.control != nil, old?.caret != nil,
              let focus, let control = focus.control, let caret = focus.caret, let role = focus.role, roles.contains(role) else { return .blocked(.notFound) }
        if focus.takesSelectedText { return .open(.selectedText, control, caret) }
        // 往只读的地方发按键会触发对方的单键快捷键。
        if focus.takesValue, now.canPostKeys { return .open(.keys, control, caret) }
        return .blocked(.notFound)
    }

    /// 光标正好前移了这么多字才算写进去了；读得到全文长度时，它也要多出这么多。
    static func isWritten(_ text: String, from old: Caret, to new: Caret) -> Bool {
        let added = text.utf16.count
        if let before = old.count, let after = new.count, after != before + added { return false }
        return new.length == 0 && new.location == old.location + added
    }

    /// 换行和制表符在别的应用里等于按回车、跳到下一格，一律换成空格（MIC-06）。
    static func plain(_ text: String) -> String {
        text.split { $0.isNewline || $0.unicodeScalars.contains { $0.properties.generalCategory == .control } }.joined(separator: " ")
    }
    /// 一个按键事件最多带这么多 UTF-16 单元，多的会被系统丢掉。
    static let unitsPerKey = 20
    /// 按字素切，一个表情不会断成两半；单个字素就超长时才在里面切。
    static func pieces(_ text: String) -> [String] {
        var pieces: [String] = [], piece = ""
        func add(_ part: String) {
            if piece.utf16.count + part.utf16.count > unitsPerKey { pieces.append(piece); piece = "" }
            piece += part
        }
        for character in text {
            if character.utf16.count <= unitsPerKey { add(String(character)) } else { character.unicodeScalars.forEach { add(String($0)) } }
        }
        return pieces + (piece.isEmpty ? [] : [piece])
    }
}
