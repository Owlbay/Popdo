import Foundation
import Words

/// 把一条历史放回剪贴板。先备齐再写，备不齐就不碰剪贴板（HIS-05）。
enum Copying {
    enum Refusal: Equatable, Sendable {
        case imageUnreadable, filesMissing(Int), notWritten
        var text: String {
            switch self {
            case .imageUnreadable: tr("没有复制：图片读不出来")
            case .filesMissing(let count): tr("没有复制：有 \(count) 个文件找不到")
            case .notWritten: tr("没能写入剪贴板，再试一次")
            }
        }
        /// 再试也没用，只能删掉这一条。
        var isPermanent: Bool { self != .notWritten }
    }
    /// 在后台调用：要读原件。
    static func items(for payload: Payload, plain: Bool, exists: (URL) -> Bool) -> Result<[PasteboardWrite], Refusal> {
        switch payload {
        case .text(let text, let rich):
            return .success([PasteboardWrite((plain ? [:] : rich).merging([Snapshot.text: Data(text.utf8)]) { $1 })])
        case .image(let type, let original):
            guard let data = original.flatMap({ FileManager.default.contents(atPath: $0.path) }) else { return .failure(.imageUnreadable) }
            return .success([PasteboardWrite([type: data])])
        case .files(let files):
            // 只复制剩下的，用户粘贴时才发现少了，比不复制更糟。
            let missing = files.filter { !exists($0) }.count
            if missing > 0 { return .failure(.filesMissing(missing)) }
            return .success(files.map { PasteboardWrite([Snapshot.file: Data($0.absoluteString.utf8)]) })
        }
    }
}
extension Copying.Refusal: Error {}
