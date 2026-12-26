import Contracts
import SpeechCommon
import Words

/// 收音为什么中途停了。照常可以校对、复制、翻译，但不再插入（MIC-03）。
enum Interruption: Equatable {
    case locked, asleep, disconnected, revoked
    var text: String {
        switch self {
        case .locked: tr("锁屏后停止录音，后面的没录上")
        case .asleep: tr("电脑休眠后停止录音，后面的没录上")
        case .disconnected: tr("麦克风断开，后面的没录上")
        case .revoked: tr("麦克风权限关了，后面的没录上")
        }
    }
}

/// 浮条上的提示：一句话加至多一个按钮。
enum Tip: Equatable {
    case denied(Permission)
    /// 占用者在界面里的叫法。
    case busy(String)
    case noSound, noMicrophone, unsupported, unavailable, noResult, noService
    /// 首选的服务在，但现在用不了：没测过、密钥无效。
    case blocked(service: String, reason: String)
    /// 外接服务没给出结果；片段留着时才能「重新发送…」。
    case failed(title: String, detail: String?, canResend: Bool)
    /// 收音中断时还没发给外接服务：不自动发，由用户决定（SES-03）。
    case unsent(Interruption)
    /// 授权时已经松手。
    case pressAgain(String?)

    var text: String {
        switch self {
        case .denied(.speechRecognition): tr("没有语音识别权限")
        case .denied: tr("没有麦克风权限")
        case .busy(let user): tr("\(user)正在用麦克风")
        case .noSound: tr("没听到声音")
        case .noMicrophone: tr("没有可用的麦克风")
        case .unsupported: tr("系统识别不了这种语言")
        case .unavailable: tr("系统识别现在用不了")
        case .noResult: tr("没有转写出来")
        case .noService: tr("还没有转写服务")
        case .blocked(let service, _): service
        case .failed(let title, _, _): title
        case .unsent(let why): why.text
        case .pressAgain(let key): key.map { tr("重新按住 \($0) 说话") } ?? tr("重新按住快捷键说话")
        }
    }
    var detail: String? {
        switch self { case .failed(_, let detail, _): detail; case .blocked(_, let reason): reason; default: nil }
    }
    var button: String? {
        switch self {
        case .denied: tr("去允许")
        case .busy(let user): tr("回到\(user)")
        case .noSound, .noResult: tr("重录")
        case .noMicrophone: tr("选麦克风…")
        case .unsupported, .unavailable: tr("更换…")
        case .noService: tr("添加服务…")
        case .blocked: tr("服务设置…")
        case .failed(_, _, let canResend): canResend ? tr("重新发送…") : tr("重录")
        case .unsent: tr("发送…")
        case .pressAgain: nil
        }
    }
    /// 没转写出来，录音还在。
    static let unanswered = Self.failed(title: Self.noResult.text, detail: nil, canResend: true)
    /// 按钮带去设置里的哪一处；当场能做的为 nil。
    var place: RevealTarget? {
        switch self {
        case .denied(let permission): .permission(permission)
        case .noMicrophone: .feature("speech", anchor: DictationAnchor.microphone)
        case .unsupported, .unavailable: .feature("speech", anchor: DictationAnchor.language)
        case .noService, .blocked: .services(purpose: "transcribe")
        default: nil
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
        case .blocked(let service, let reason): .failed(.told, tr("\(service)：\(reason)"))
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
        case .changed: Note(text: tr("输入位置已改变，文字还在这里"))
        case .secure: Note(text: tr("密码框里不能插入"))
        case .terminal: Note(text: tr("终端里不能插入"))
        case .hasSelection: Note(text: tr("插入会盖掉选中的文字"))
        case .notFound: Note(text: tr("没找到输入位置"))
        case .needsPermission: Note(text: tr("插入需要「\(Permission.accessibility.shortName)」权限"), hasAllow: true)
        }
    }
    static func unverified(_ app: String?) -> Self { Note(text: app.map { tr("可能已插入，先看看「\($0)」") } ?? tr("可能已插入，先看看原来的位置")) }
    static let copyFailed = Self(text: tr("没有复制，剪贴板写不进去"))
    static let translateFailed = Self(text: tr("现在翻译不了"))
    static let redoFailed = Self(text: tr("现在录不了"))
}

enum Wording {
    static let title = tr("听写")
    static let limit = 45, countdown = 5

    /// 时长那一格：第一秒内「正在听」，之后是时长，最后 5 秒倒数。
    static func clock(_ seconds: Int) -> (text: String, isUrgent: Bool) {
        if seconds <= 0 { return (tr("正在听"), false) }
        if seconds >= limit - countdown { return (tr("还剩 \(max(1, limit - seconds)) 秒"), true) }
        return (Words.clock(.seconds(seconds)), false)
    }
    /// 点按模式的主按钮。
    static func stop(_ key: String?) -> String { key.map { tr("停止 \($0)") } ?? tr("停止") }

    /// 听写结果是一段话：换行一律变成空格，写进别的应用时就不会替用户按下回车（MIC-06）。
    static func oneLine(_ text: String) -> String {
        text.split(whereSeparator: \.isNewline).joined(separator: " ")
    }
}
