import AppKit
import AppWords
import Contracts
import UniformTypeIdentifiers

/// 图片文件的打开与保存。每个组件一份，打开的图像因此直接记在它名下。
@MainActor final class SystemImageFiles: ImageFiles {
    private let owner: Owner
    private let choose: (NSSavePanel) async -> URL?
    /// - Parameter choose: 弹出面板并等待结果，nil 即取消。测试据此直接给出位置。
    init(owner: Owner, choose: @escaping (NSSavePanel) async -> URL?) {
        self.owner = owner; self.choose = choose
    }
    /// 弹真的面板。
    convenience init(owner: Owner, focus: FocusKeeper) { self.init(owner: owner) { await Prompt.show($0, focus: focus) } }

    func pick() async throws(ActionError) -> ImageRef { try await pickNamed().image }
    func pickNamed() async throws(ActionError) -> PickedImage {
        try owner.checkActive()
        let panel = NSOpenPanel()
        panel.allowedContentTypes = ImageDecoding.types
        guard let url = await choose(panel) else { throw .cancelled }
        return try await open(url)
    }
    func open(_ url: URL) async throws(ActionError) -> PickedImage {
        PickedImage(image: try await load(FileRef(url, grant: .openPanel)), name: url.lastPathComponent)
    }

    func load(_ file: FileRef) async throws(ActionError) -> ImageRef {
        try await owner.run(tr("读取图片"), work: { [owner] in
            let data: Data
            do { data = try Data(contentsOf: file.url) } catch { throw ActionError.failed(.file, tr("读不了这个文件，可能被移走或没有权限")) }
            return try ImageDecoding.decode(data, owner: owner)
        }, commit: { $0 })
    }

    func save(_ image: ImageRef, suggestedName: String) async throws(ActionError) -> FileRef {
        try await save(image, suggestedName: suggestedName) {}
    }
    func save(_ image: ImageRef, suggestedName: String, onChosen: @escaping @MainActor () -> Void) async throws(ActionError) -> FileRef {
        try owner.checkActive()
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = suggestedName
        panel.canCreateDirectories = true
        guard let url = await choose(panel) else { throw .cancelled }
        onChosen()

        let partial = url.deletingLastPathComponent().appending(path: ".Popdo-\(UUID().uuidString).partial")
        defer { try? FileManager.default.removeItem(at: partial) }   // 替换成功后它已不在，这里只清失败与取消留下的
        // 替换放在 commit 里：取消或停用都在它之前判定，因此不会出现「报了取消、文件却已改掉」。
        return try await owner.run(tr("保存图片"), work: {
            do { try image.pngData().write(to: partial, options: .withoutOverwriting) } catch { throw Self.explain(error) }
        }, commit: { () -> Result<FileRef, ActionError> in
            guard rename(partial.path, url.path) == 0 else { return .failure(Self.explain(POSIXError(.init(rawValue: errno) ?? .EIO))) }
            return .success(FileRef(url, grant: .ownExport))
        }).get()
    }
    private nonisolated static func explain(_ error: any Error) -> ActionError {
        if let error = error as? ActionError { return error }
        let full = (error as? CocoaError)?.code == .fileWriteOutOfSpace || (error as? POSIXError)?.code == .ENOSPC
        return full ? .failed(.diskFull, tr("磁盘空间不足，图片没有保存")) : .failed(.file, tr("存不到这里，换个文件夹"))
    }
}
