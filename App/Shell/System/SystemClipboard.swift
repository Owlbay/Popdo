import AppKit
import AppWords
import Contracts
import UniformTypeIdentifiers

/// 显式剪贴板读写。每个组件一份，解码出的图像因此直接记在它名下。
@MainActor final class SystemClipboard: Clipboard {
    private let owner: Owner, pasteboard: NSPasteboard
    /// - Parameter pasteboard: 测试传入自己命名的剪贴板，不碰用户的。
    init(owner: Owner, pasteboard: NSPasteboard) { self.owner = owner; self.pasteboard = pasteboard }

    func write(_ content: Content) async throws(ActionError) {
        try owner.checkActive()
        let item = NSPasteboardItem()
        switch content {
        case .empty: throw Self.nothing
        case .text(let text): try set(text, on: item)
        case .lines(let lines): try set(lines.flatMap { [$0.text, $0.translation].compactMap(\.self) }.joined(separator: "\n"), on: item)
        case .file(let file), .video(let file): item.setString(file.url.absoluteString, forType: .fileURL)
        case .image(let image):
            item.setData(try await owner.run(tr("编码图像"), work: { try image.pngData() }, commit: { $0 }), forType: .png)
        }
        // 到这里内容已经备齐，清空与写入之间不再有会失败的步骤。
        pasteboard.clearContents()
        guard pasteboard.writeObjects([item]) else { throw .failed(.clipboard, tr("没能写入剪贴板，再试一次")) }
    }

    private static let nothing = ActionError.failed(.clipboard, tr("没有可以复制的内容"))
    /// 空文字也算没有内容，与 `read` 一致：否则 OCR 没有结果时点复制，会清掉用户原来的内容。
    private func set(_ text: String, on item: NSPasteboardItem) throws(ActionError) {
        if text.isEmpty { throw Self.nothing }
        item.setString(text, forType: .string)
    }

    func read(_ kinds: Set<Content.Kind>) async throws(ActionError) -> Content {
        try owner.checkActive()
        let items = pasteboard.pasteboardItems ?? []
        let urls = items.compactMap { $0.string(forType: .fileURL).flatMap(URL.init(string:)) }.filter(\.isFileURL)
        if urls.count > 1 { throw .failed(.clipboard, tr("剪贴板里有多个文件，一次只能用一个")) }
        // 有文件时只看文件：访达附带的图标和文件名不是用户想交出的内容。
        if let url = urls.first {
            // 粘贴与拖入同属用户主动交入（EntryID.intake），共用一种授权来源。
            let file = FileRef(url.standardizedFileURL, grant: .drop), type = UTType(filenameExtension: url.pathExtension)
            if kinds.contains(.image), type?.conforms(to: .image) == true {
                return .image(try await SystemImageFiles(owner: owner, choose: { _ in nil }).load(file))
            }
            if kinds.contains(.video), type?.conforms(to: .movie) == true { return .video(file) }
            if kinds.contains(.file) { return .file(file) }
        } else {
            if kinds.contains(.image), let data = pasteboard.data(forType: .png) ?? pasteboard.data(forType: .tiff) {
                return .image(try await owner.run(tr("解码图像"), work: { [owner] in try ImageDecoding.decode(data, owner: owner) }, commit: { $0 }))
            }
            if kinds.contains(.text), let text = pasteboard.string(forType: .string), !text.isEmpty { return .text(text) }
        }
        throw .failed(.clipboard, Self.missing(kinds))
    }
    /// 现在用到的几种要法各一整句，别的合说一句。
    private static func missing(_ kinds: Set<Content.Kind>) -> String {
        switch kinds {
        case [.image]: tr("剪贴板里没有图片")
        case [.text]: tr("剪贴板里没有文字")
        case [.image, .text]: tr("剪贴板里没有图片或文字")
        case [.video]: tr("剪贴板里没有视频")
        case [.file]: tr("剪贴板里没有文件")
        default: tr("剪贴板里没有可以用的内容")
        }
    }
}
