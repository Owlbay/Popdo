import Contracts
import SpeechCommon

/// 收音为什么中途停了。照常可以校对、复制、翻译，但不再插入（MIC-03）。
enum Interruption: Equatable {
    case locked, asleep, disconnected, revoked
    var text: String {
        switch self {
        case .locked: "锁屏后停止录音，后面的没录上"
        case .asleep: "电脑休眠后停止录音，后面的没录上"
        case .disconnected: "麦克风断开，后面的没录上"
        case .revoked: "麦克风权限关了，后面的没录上"
        }
    }
}

/// 浮条上的提示：一句话加至多一个按钮。
enum Tip: Equatable {
    case denied(Permission)
    /// 占用者在界面里的叫法。
    case busy(String)
    case noSound, noMicrophone, unsupported, unavailable, noResult, noService
    /// 外接服务没给出结果；片段留着时才能「重新发送…」。
    case failed(title: String, detail: String?, canResend: Bool)
    /// 收音中断时还没发给外接服务：不自动发，由用户决定（SES-03）。
    case unsent(Interruption)
    /// 授权时已经松手。
    case pressAgain(String?)

    var text: String {
        switch self {
        case .denied(.speechRecognition): "没有语音识别权限"
        case .denied: "没有麦克风权限"
        case .busy(let user): "\(user)正在用麦克风"
        case .noSound: "没听到声音"
        case .noMicrophone: "没有可用的麦克风"
        case .unsupported: "系统识别不了这种语言"
        case .unavailable: "系统识别现在用不了"
        case .noResult: "没有转写出来"
        case .noService: "还没有转写服务"
        case .failed(let title, _, _): title
        case .unsent(let why): why.text
        case .pressAgain(let key): "重新按住\(key.map { " \($0) " } ?? "快捷键")说话"
        }
    }
    var detail: String? { if case .failed(_, let detail, _) = self { detail } else { nil } }
    var button: String? {
        switch self {
        case .denied: "去允许"
        case .busy(let user): "回到\(user)"
        case .noSound, .noResult: "重录"
        case .noMicrophone: "选麦克风…"
        case .unsupported, .unavailable: "更换…"
        case .noService: "添加服务…"
        case .failed(_, _, let canResend): canResend ? "重新发送…" : "重录"
        case .unsent: "发送…"
        case .pressAgain: nil
        }
    }
    enum Mark { case microphoneOff, microphone, warning, failure }
    var mark: Mark {
        switch self {
        case .denied(.microphone), .busy, .noSound, .noMicrophone: .microphoneOff
        case .pressAgain: .microphone
        case .failed: .failure
        default: .warning
        }
    }
    /// 已经在浮条上交代过，宿主不再弹窗。不算故障的按取消收场，功能页也不记（框架裁决 8）。
    var error: ActionError {
        switch self {
        case .busy, .pressAgain: .cancelled
        default: .failed(.told, text)
        }
    }
}

/// 结果面板的警告条。
struct Note: Equatable {
    var text: String
    var hasAllow = false

    static func blocked(_ block: InsertionBlock) -> Self {
        switch block {
        case .changed: Note(text: "输入位置已改变，文字还在这里")
        case .secure: Note(text: "密码框里不能插入")
        case .terminal: Note(text: "终端里不能插入")
        case .hasSelection: Note(text: "插入会盖掉选中的文字")
        case .notFound: Note(text: "没找到输入位置")
        case .needsPermission: Note(text: "插入需要「辅助功能」权限", hasAllow: true)
        }
    }
    static func unverified(_ app: String?) -> Self { Note(text: "可能已插入，先看看\(app.map { "「\($0)」" } ?? "原来的位置")") }
    static let copyFailed = Self(text: "没有复制，剪贴板写不进去")
    static let translateFailed = Self(text: "现在翻译不了")
    static let redoFailed = Self(text: "现在录不了")
}

enum Wording {
    static let title = "听写"
    static let limit = 45, countdown = 5

    /// 时长那一格：第一秒内「正在听」，之后是时长，最后 5 秒倒数。
    static func clock(_ seconds: Int) -> (text: String, isUrgent: Bool) {
        if seconds <= 0 { return ("正在听", false) }
        if seconds >= limit - countdown { return ("还剩 \(max(1, limit - seconds)) 秒", true) }
        return (seconds < 10 ? "00:0\(seconds)" : "00:\(seconds)", false)
    }
    /// 点按模式的主按钮。
    static func stop(_ key: String?) -> String { key.map { "停止 \($0)" } ?? "停止" }

    /// 听写结果是一段话：换行一律变成空格，写进别的应用时就不会替用户按下回车（MIC-06）。
    static func oneLine(_ text: String) -> String {
        text.split(whereSeparator: \.isNewline).joined(separator: " ")
    }
    /// 接着上一段再录的，拼在后面。两边都是字母、数字这类要空格分词的文字时补一个空格，中文不补。
    static func join(_ old: String, _ new: String) -> String {
        guard let last = old.last, let first = new.first else { return old + new }
        func needsSpace(_ c: Character) -> Bool { !c.isWhitespace && c.unicodeScalars.allSatisfy { $0.value < 0x2E80 } }
        let isTight = !(needsSpace(last) && needsSpace(first)) || first.isPunctuation
        return old + (isTight ? "" : " ") + new
    }
}
