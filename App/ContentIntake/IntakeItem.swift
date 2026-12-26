import AppWords
import Contracts
import CoreGraphics
import Foundation

/// 用户这一次明确交来的东西，还没看是什么。只认系统交来的文件地址，文字里写的路径永远只是文字（CTL-08）。
enum IntakeParcel: Sendable {
    case file(FileRef)
    /// 没有文件的图片，如从网页里拖来的、剪贴板里的。`name` 只用来显示。
    case image(Data, name: String)
    case text(String)
    case failure(IntakeFailure)

    var name: String {
        switch self {
        case .file(let file): file.url.lastPathComponent
        case .image(_, let name): name
        case .text, .failure: ""
        }
    }
}

/// 认清了的一项。只读过图片头与缩略图，整张图等选了要用它的动作才解。
struct IntakeItem: Sendable {
    enum Kind: Sendable {
        case image, video
        /// 不含应用、照片图库这类看起来是一个文件的。
        case folder, other
    }
    enum Origin: Sendable { case file(FileRef), data(Data) }
    var kind: Kind, name: String, detail: String?, origin: Origin, thumbnail: CGImage?

    var file: FileRef? { if case .file(let file) = origin { file } else { nil } }
    var symbol: String { switch kind { case .image: "photo"; case .video: "play.rectangle"; case .folder: "folder"; case .other: "doc" } }
}

enum IntakeFailure: Error, Equatable {
    case many, unreadable(String?), promise, noImage, denied

    var text: String {
        switch self {
        case .many: tr("一次只能放一个")
        case .unreadable(let name?): tr("读不了「\(name)」")
        case .unreadable(nil): tr(key: .init("intake.unreadableFile", defaultValue: "读不了「文件」", comment: "不知道文件名时"))
        case .promise: tr("这里收不了，先存成文件")
        case .noImage: tr("剪贴板里没有图片")
        case .denied: tr("系统不让读剪贴板")
        }
    }
    /// 换一张图片就能接着做的，给「选图片…」。
    var offersPick: Bool { self != .promise }
}
