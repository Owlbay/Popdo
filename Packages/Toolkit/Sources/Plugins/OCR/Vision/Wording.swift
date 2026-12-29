import Contracts
import Foundation
import OCRCommon
import Words

/// 界面上出现的全部句子。要改文字只改这里，`WordingTests` 逐条核对。
enum Wording {
    static let title = tr("OCR")
    static let recognizing = tr("识别中"), empty = tr("没有文字"), failed = tr("识别失败"), changed = tr("图片改过了"), unsent = tr("还没发送")
    static let columns = tr("多栏，顺序可能不对"), seam = tr("有几行可能断开了"), cut = tr("没有认完，后面还有文字"), doubtful = tr("可能认错")
    static let noPicture = tr("剪贴板里没有图片"), pickFile = tr("选文件…")
    static let recognize = tr("识别"), retry = tr("重试"), send = tr("发送…"), stop = tr("停止"), narrow = tr("缩小范围"), whole = tr("识别整张"), useSystem = tr("用系统识别"), dismiss = tr("关闭"), cancel = tr("取消")
    static let again = tr("重新选"), copyText = tr("复制文字"), review = tr("校对"), reviewInWindow = tr("在窗口中校对")
    static let copy = tr("复制"), copied = tr("已复制"), translate = tr("翻译")
    static let engine = tr("识别服务"), system = tr("系统"), unusable = tr("用不了"), serviceSettings = tr("服务设置…")
    static let service = tr(key: .init("service.one", defaultValue: "服务", comment: "OCR 用哪一家服务，右边写着它的名字"))
    static let selectAll = tr("全选"), copyStyle = tr("复制时"), original = tr("原图"), list = tr("识别出的文字"), progressName = tr("识别进度")

    static let askDownload = tr("下载公式模型？"), modelDownload = tr("下载公式模型"), downloading = tr("正在下载公式模型")
    static let downloaded = tr("公式模型已下载"), pickFormula = tr("框选公式"), notDownloaded = tr("公式模型没有下载"), tryAgain = tr("再试一次")
    static let download = tr(key: .init("download.start", defaultValue: "下载", comment: "按钮：开始下载"))
    static func aboutDownload(_ bytes: Int) -> String { tr("\(Words.size(bytes))，来自 GitHub，只需下载一次。框选的图片只在本机识别，不会上传。") }
    static func percent(_ value: Int) -> String { "\(value)%" }
    /// 用户自己取消的不说。
    static func reason(for failure: FormulaModelFailure) -> String? {
        switch failure {
        case .offline: tr("没有网络")
        case .noSpace(let text): text
        case .rejected: tr("下载的文件没有通过核对，已删除")
        case .unavailable: tr("现在下载不了，稍后再试")
        case .busy, .cancelled: nil
        }
    }

    static func progress(_ done: Int, _ total: Int) -> String { "\(done) / \(total)" }
    /// 放进句子前先照地区写好，和同一句里当数量传的那个数写法一致（过千有分位）。
    private static func number(_ value: Int) -> String { value.formatted(.number.locale(Words.locale)) }
    /// 功能页与「正在运行」页上的进度。
    static func parts(_ done: Int, _ total: Int) -> String { tr("\(number(done)) / \(total) 段") }
    static func count(_ chosen: Int, of total: Int) -> String { tr("\(number(chosen)) / \(total) 行") }
    /// 没有勾选时按钮不写行数。
    static func button(_ name: String, _ lines: Int) -> String { lines == 0 ? name : tr("\(name) \(lines) 行") }
    /// 两个按钮的悬停提示与旁白名称。按钮上为了省宽度只写数字，这里说全是几行。
    static func translateFull(_ lines: Int) -> String { lines == 0 ? translate : tr("翻译 \(lines) 行") }
    static func copyFull(_ lines: Int) -> String { lines == 0 ? copy : tr("复制 \(lines) 行") }
    static func unavailable(_ service: String) -> String { service.isEmpty ? tr("OCR 服务用不了") : tr("「\(service)」用不了") }
    static func tooLarge(_ bytes: Int, limit: Int?) -> String {
        // 超出一点点时也要看得出超了，所以大小往上取。
        func size(_ bytes: Int, _ rule: FloatingPointRoundingRule) -> String { (Double(bytes) / 1_048_576).formatted(.number.precision(.fractionLength(0...1)).rounded(rule: rule).locale(Words.locale)) }
        return limit.map { tr("\(size(bytes, .up)) MB，服务上限 \(size($0, .down)) MB") } ?? tr("\(size(bytes, .up)) MB，超过服务上限")
    }
    static func style(_ style: OcrPreferences.CopyStyle) -> String { switch style { case .keepLines: tr("保留换行"); case .mergeParagraphs: tr("合并段落") } }
    /// 标题旁边：图从哪里来。不知道就不写。
    static func origin(_ origin: OcrOrigin) -> String? {
        switch origin {
        case .screenshot: tr("截图")
        case .clipboard: tr("剪贴板")
        case .file(let name): name
        case .pin: tr("贴图")
        case .editor: tr("编辑")
        case .other: nil
        }
    }
    /// 校对窗口的标题，如「OCR 贴图」。英文两个词直接挨着会连成一个词组。
    static func windowTitle(_ origin: OcrOrigin) -> String {
        [title, Self.origin(origin)].compactMap(\.self).joined(separator: Words.language == .zhHans ? " " : " — ")
    }
    /// 复制、交给翻译没有办成时的原因。用户自己取消的不说。
    static func text(for error: ActionError) -> String? {
        switch error {
        case .cancelled: nil
        case .failed(_, let text), .needsSetup(let text): text
        case .stale: changed
        case .busy: tr("先结束正在进行的任务")
        case .disabled, .missing, .notAccepted, .needsPermission: tr("现在不能这样做")
        }
    }
}
