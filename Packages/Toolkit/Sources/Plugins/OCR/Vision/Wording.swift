import Contracts
import Foundation
import OCRCommon
import Words

/// 界面上出现的全部句子。要改文字只改这里，`WordingTests` 逐条核对。
enum Wording {
    static let title = "识字"
    static let recognizing = "识别中", empty = "没有文字", failed = "识别失败", changed = "图片改过了", unsent = "还没发送"
    static let columns = "多栏，顺序可能不对", seam = "有几行可能断开了", cut = "没有认完，后面还有文字", doubtful = "可能认错"
    static let noPicture = "剪贴板里没有图片", pickFile = "选文件…"
    static let recognize = "识别", retry = "重试", send = "发送…", stop = "停止", narrow = "缩小范围", whole = "识别整张", useSystem = "用系统识别", dismiss = "关闭", cancel = "取消"
    static let again = "重新选", copyText = "复制文字", review = "校对", reviewInWindow = "在窗口中校对"
    static let copy = "复制", copied = "已复制", translate = "翻译"
    static let engine = "识别服务", system = "系统", services = "服务", unusable = "用不了", engineOnce = "仅这次", serviceSettings = "服务设置…"
    static let selectAll = "全选", copyStyle = "复制时", original = "原图", list = "识别出的文字"

    static func progress(_ done: Int, _ total: Int) -> String { "\(done) / \(total)" }
    /// 功能页与「正在运行」页上的进度。
    static func parts(_ done: Int, _ total: Int) -> String { "\(done) / \(total) 段" }
    static func count(_ chosen: Int, of total: Int) -> String { "\(chosen) / \(total) 行" }
    /// 没有勾选时按钮不写行数。
    static func button(_ name: String, _ lines: Int) -> String { lines == 0 ? name : "\(name) \(lines) 行" }
    static func unavailable(_ service: String) -> String { service.isEmpty ? "识字服务用不了" : "「\(service)」用不了" }
    static func tooLarge(_ bytes: Int, limit: Int?) -> String {
        // 超出一点点时也要看得出超了，所以大小往上取。
        func size(_ bytes: Int, _ rule: FloatingPointRoundingRule) -> String { (Double(bytes) / 1_048_576).formatted(.number.precision(.fractionLength(0...1)).rounded(rule: rule).locale(Words.locale)) }
        return "\(size(bytes, .up)) MB，" + (limit.map { "服务上限 \(size($0, .down)) MB" } ?? "超过服务上限")
    }
    static func style(_ style: OcrPreferences.CopyStyle) -> String { switch style { case .keepLines: "保留换行"; case .mergeParagraphs: "合并段落" } }
    /// 标题旁边：图从哪里来。不知道就不写。
    static func origin(_ origin: OcrOrigin) -> String? {
        switch origin {
        case .screenshot: "截图"
        case .clipboard: "剪贴板"
        case .file(let name): name
        case .pin: "贴图"
        case .editor: "编辑"
        case .other: nil
        }
    }
    /// 复制、交给翻译没有办成时的原因。用户自己取消的不说。
    static func text(for error: ActionError) -> String? {
        switch error {
        case .cancelled: nil
        case .failed(_, let text), .needsSetup(let text): text
        case .stale: changed
        case .busy: "先结束正在进行的任务"
        case .disabled, .missing, .notAccepted, .needsPermission: "现在不能这样做"
        }
    }
}
