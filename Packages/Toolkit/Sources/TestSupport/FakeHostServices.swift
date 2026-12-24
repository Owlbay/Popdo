import Contracts
import CoreGraphics
import Foundation

@MainActor public final class FakeClipboard: Clipboard {
    public private(set) var writes: [Content.Kind] = []
    public private(set) var image: CGImage?
    public var error: ActionError?
    public var owner: Owner?
    public init() {}
    public func write(_ content: Content) async throws(ActionError) {
        if let error { throw error }
        if case .image(let ref) = content { image = try ref.cgImage() }
        writes.append(content.kind)
    }
    public func read(_ kinds: Set<Content.Kind>) async throws(ActionError) -> Content {
        guard kinds.contains(.image), let image, let owner else { throw .failed(.clipboard, "剪贴板里没有可用内容") }
        return .image(try ImageRef(copying: image, scale: 1, owner: owner))
    }
}

@MainActor public final class FakeImageFiles: ImageFiles {
    public private(set) var saved: [CGImage] = []
    /// 每次给保存面板的默认文件名。
    public private(set) var names: [String] = []
    /// 保存面板弹出时调用，可在里面查看或改变别的状态。
    public var onSave: () -> Void = {}
    /// 设了就停在「面板开着」；与正式实现一样，Task 取消时收起面板并抛 `.cancelled`。
    public var panel: Gate?
    /// 设了就停在「位置已选定、正在写」；与正式实现一样，写完才看 Task 是否已取消。
    public var writing: Gate?
    public var error: ActionError?
    public var owner: Owner?
    public init() {}
    /// 打开面板里选中的文件，nil 即按了取消。图是 `load` 给的那一张。
    public var picked: URL?
    public func pick() async throws(ActionError) -> ImageRef { try await pickNamed().image }
    public func pickNamed() async throws(ActionError) -> PickedImage {
        guard let picked else { throw .cancelled }
        return PickedImage(image: try await load(FileRef(picked, grant: .openPanel)), name: picked.lastPathComponent)
    }
    public func load(_ file: FileRef) async throws(ActionError) -> ImageRef {
        guard let owner else { throw .stale }
        return try ImageRef(copying: TestImage.make(), scale: 1, owner: owner)
    }
    public func save(_ image: ImageRef, suggestedName: String) async throws(ActionError) -> FileRef {
        try await save(image, suggestedName: suggestedName) {}
    }
    public func save(_ image: ImageRef, suggestedName: String, onChosen: @escaping @MainActor () -> Void) async throws(ActionError) -> FileRef {
        names.append(suggestedName)
        onSave()
        if let panel {
            let (closed, close) = AsyncStream<Void>.makeStream()
            Task { await panel.wait(); close.yield() }
            for await _ in closed { break }
            if Task.isCancelled { throw .cancelled }
        }
        onChosen()
        if let writing { await writing.wait(); if Task.isCancelled { throw .cancelled } }
        if let error { throw error }
        saved.append(try image.cgImage())
        return FileRef(URL(filePath: "/dev/null"), grant: .ownExport)
    }
}

@MainActor public final class FakePermissions: PermissionAccess {
    public var granted: Set<Permission> = Set(Permission.allCases)
    /// 用户在授权弹窗里的选择；闭包里可以顺便改变别的状态，模拟等待期间的变化。
    public var onRequest: (Permission) async -> Bool = { _ in false }
    public private(set) var asked: [Permission] = []
    /// 以前就问过的，模拟上次运行留下的记录。
    public var askedBefore: Set<Permission> = []
    public init() {}
    public func isGranted(_ permission: Permission) -> Bool { granted.contains(permission) }
    public func request(_ permission: Permission, reason: String) async -> Bool {
        asked.append(permission)
        if await onRequest(permission) { granted.insert(permission) }
        return granted.contains(permission)
    }
    public func openSettings(_ permission: Permission) {}
    public func wasAsked(_ permission: Permission) -> Bool { askedBefore.contains(permission) || asked.contains(permission) }
}
