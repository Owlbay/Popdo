import Contracts
import Foundation

/// 数据目录替身：真实的文件夹，建在本对象独有的临时目录里，释放时删掉。
@MainActor public final class FakeDataFolder {
    public let root = FileManager.default.temporaryDirectory.appending(path: "ToolkitData-\(UUID().uuidString)")
    /// 设了就在取目录时抛，模拟磁盘不可写。
    public var error: ActionError?
    public init() {}
    deinit { try? FileManager.default.removeItem(at: root) }

    /// 不存在返回 nil，不创建。
    public func existing(_ kind: DataClass, of component: ComponentID) -> URL? {
        let url = location(kind, component)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }
    /// 替组件先放好目录，模拟上次运行留下的数据。
    @discardableResult public func make(_ kind: DataClass, for component: ComponentID) throws(ActionError) -> URL {
        if let error { throw error }
        let url = location(kind, component)
        do {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        } catch { throw .failed(.file, "无法创建数据目录") }
        return url
    }
    /// - Parameter component: 给谁的目录。设置区的 Owner 是宿主租约，所以单独传；给组件发时不用填。
    public func service(for owner: Owner, component: ComponentID? = nil) -> any DataFolder {
        Door(fake: self, owner: owner, component: component ?? owner.component)
    }
    private func location(_ kind: DataClass, _ component: ComponentID) -> URL {
        root.appending(path: component.rawValue).appending(path: kind.rawValue)
    }
    private final class Door: DataFolder {
        let fake: FakeDataFolder, owner: Owner, component: ComponentID
        init(fake: FakeDataFolder, owner: Owner, component: ComponentID) { self.fake = fake; self.owner = owner; self.component = component }
        func url(_ kind: DataClass) throws(ActionError) -> URL {
            try owner.checkActive()
            return try fake.make(kind, for: component)
        }
    }
}
