import AppKit
import AppWords
import Contracts

/// 从拖来的或剪贴板的那块内容里取出一项。只看用户交来的这些，不看同目录的别的文件。
@MainActor enum IntakeDrop {
    private static let images: [NSPasteboard.PasteboardType] = [.png, .tiff]
    private static let promises = NSFilePromiseReceiver.readableDraggedTypes.map { NSPasteboard.PasteboardType($0) }
    /// 面板收哪些拖入。
    static let types = [.fileURL] + images + promises + [.string]

    /// ⌘V 有没有东西可粘。
    static func canPaste(from pasteboard: NSPasteboard) -> Bool { pasteboard.availableType(from: [.fileURL] + images + [.string]) != nil }

    /// 只读原件，所以要「拷贝」；对方不给时退到不动原件的另外两种。都不给就不收，绝不认「移动」。
    static func operation(_ mask: NSDragOperation) -> NSDragOperation { [.copy, .generic, .link].first(where: mask.contains) ?? [] }
    /// 同上；面板自己拖出去的结果又经过它时不收，那不是交来的东西。
    static func operation(_ drag: any NSDraggingInfo, on panel: AnyObject) -> NSDragOperation {
        drag.draggingSource.map { $0 as AnyObject === panel } == true ? [] : operation(drag.draggingSourceOperationMask)
    }

    /// 次序：文件、图片、只许诺了文件、文字。没有认得的返回 nil。
    /// - Parameter imageName: 没有文件名的图片叫什么。
    static func accept(pasteboard: NSPasteboard, imageName: String = tr(key: .init("image.one", defaultValue: "图片", comment: "单张图片"))) -> IntakeParcel? {
        let items = pasteboard.pasteboardItems ?? []
        func has(_ types: [NSPasteboard.PasteboardType]) -> [NSPasteboardItem] { items.filter { $0.availableType(from: types) != nil } }
        guard items.count == 1 || !has(types).isEmpty else { return nil }
        guard items.count == 1 else { return .failure(.many) }
        let item = items[0]
        if item.types.contains(.fileURL) {
            // 有的应用给的是按编号写的地址，要换成路径才有文件名。
            guard let text = item.string(forType: .fileURL), let url = NSURL(string: text), url.isFileURL, let file = url.filePathURL else { return .failure(.unreadable(tr(key: .init("file.one", defaultValue: "文件", comment: "单个文件")))) }
            return .file(FileRef(file.standardizedFileURL, grant: .drop))
        }
        if let data = item.availableType(from: images).flatMap(item.data) { return .image(data, name: imageName) }
        if item.availableType(from: promises) != nil { return .failure(.promise) }
        return item.string(forType: .string).flatMap { $0.allSatisfy(\.isWhitespace) ? nil : .text($0) }
    }
    /// ⌘V 该不该当成交入。访达拷贝文件时会附带文件名那段文字，所以有文件就算；图片附带文字的（表格、文档）多半是要文字，照常粘进输入框。
    static func paste(from pasteboard: NSPasteboard) -> IntakeParcel? {
        let types = pasteboard.types ?? []
        guard types.contains(.fileURL) || !types.contains(.string) && !images.allSatisfy({ !types.contains($0) }) else { return nil }
        return accept(pasteboard: pasteboard, imageName: tr("剪贴板图片"))
    }
}
