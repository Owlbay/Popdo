import Foundation

/// 一份全新的偏好，存在独有的临时文件里，本对象释放时连目录删掉。
/// 不用固定的域名：同时跑测试的另一个工作区会把它清空。域名带进程号也不行，cfprefsd 会把空文件留在用户的偏好目录里。
@MainActor public final class ScratchDefaults {
    public let defaults: UserDefaults
    private let folder = FileManager.default.temporaryDirectory.appending(path: "ToolkitTests-\(UUID().uuidString)")
    public init() {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defaults = UserDefaults(suiteName: folder.appending(path: "defaults").path)!
    }
    deinit { try? FileManager.default.removeItem(at: folder) }
}
