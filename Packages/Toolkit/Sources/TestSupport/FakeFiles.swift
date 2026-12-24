import Contracts
import Foundation

/// 文件面板替身。保存真的写盘，默认写进本对象独有的临时目录，释放时删掉；打开、显示、预览只记录。
@MainActor public final class FakeFiles {
    public private(set) var picks: [FilePick] = []
    /// 用户在打开面板里选了什么；nil 即取消。
    public var onPick: (FilePick) -> URL? = { _ in nil }
    /// 每次给保存面板的默认文件名。
    public private(set) var names: [String] = []
    /// 用户把它存到哪里；nil 即取消。
    public var onSave: (String) -> URL?
    /// 存成了的。
    public private(set) var saved: [URL] = []
    public private(set) var opened: [URL] = [], revealed: [[URL]] = [], previewed: [URL] = []
    /// 设了就停在「面板开着」；与正式实现一样，Task 取消或组件停用时收起并抛 `.cancelled`。
    public var panel: Gate?
    /// 打开失败、写到一半失败时抛的错。
    public var error: ActionError?
    public let folder: URL
    public init() {
        let folder = FileManager.default.temporaryDirectory.appending(path: "ToolkitFiles-\(UUID().uuidString)")
        self.folder = folder
        onSave = { folder.appending(path: $0) }
    }
    deinit { try? FileManager.default.removeItem(at: folder) }

    public func service(for owner: Owner) -> any FileAccess { Door(fake: self, owner: owner) }
    private func pick(_ request: FilePick, _ owner: Owner) async throws(ActionError) -> FileRef {
        try owner.checkActive()
        picks.append(request)
        guard await panel.stayOpen(for: owner), let url = onPick(request) else { throw .cancelled }
        return FileRef(url, grant: .openPanel)
    }
    private func save(_ name: String, _ owner: Owner, _ onChosen: @MainActor () -> Void,
                      _ write: @escaping @Sendable (URL) async throws -> Void) async throws(ActionError) -> FileRef {
        try owner.checkActive()
        names.append(name)
        guard await panel.stayOpen(for: owner), let url = onSave(name) else { throw .cancelled }
        onChosen()
        let place = url.deletingLastPathComponent(), part = place.appending(path: ".\(UUID().uuidString).partial")
        defer { try? FileManager.default.removeItem(at: part) }
        // 与 `SystemImageFiles` 同一写法：替换放在 commit 里，取消或停用都在它之前判定。
        return try await owner.run("保存文件", work: {
            do {
                try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
                try await write(part)
            } catch { throw Self.explain(error) }
        }, commit: { () -> Result<FileRef, ActionError> in
            if let error { return .failure(error) }
            let manager = FileManager.default
            do {
                if manager.fileExists(atPath: url.path) { _ = try manager.replaceItemAt(url, withItemAt: part) } else { try manager.moveItem(at: part, to: url) }
            } catch { return .failure(Self.explain(error)) }
            saved.append(url)
            return .success(FileRef(url, grant: .ownExport))
        }).get()
    }
    private nonisolated static func explain(_ error: any Error) -> ActionError {
        error as? ActionError ?? (error is CancellationError ? .cancelled : .failed(.file, "没有存成"))
    }
    private final class Door: FileAccess {
        let fake: FakeFiles, owner: Owner
        init(fake: FakeFiles, owner: Owner) { self.fake = fake; self.owner = owner }
        func pick(_ request: FilePick) async throws(ActionError) -> FileRef { try await fake.pick(request, owner) }
        func save(suggestedName: String, type: String, onChosen: @escaping @MainActor () -> Void,
                  write: @escaping @Sendable (URL) async throws -> Void) async throws(ActionError) -> FileRef {
            try await fake.save(suggestedName, owner, onChosen, write)
        }
        func open(_ file: URL) async throws(ActionError) {
            try owner.checkActive()
            if let error = fake.error { throw error }
            fake.opened.append(file)
        }
        func reveal(_ files: [URL]) { if owner.isActive { fake.revealed.append(files) } }
        func preview(_ file: URL) { if owner.isActive { fake.previewed.append(file) } }
    }
}
