import Foundation
@testable import SearchApps
import Testing

/// 真的读盘，只在自己的临时目录里。
@Suite final class 读应用文件夹 {
    private let root = URL(filePath: SystemAppFolders.real(FileManager.default.temporaryDirectory.path)).appending(path: "SearchApps-\(UUID().uuidString)")
    private let disk = SystemAppFolders()
    deinit { try? FileManager.default.removeItem(at: root) }
    @discardableResult private func app(_ path: String, id: String = "x", info: [String: Any] = [:], contents: String = "Contents") throws -> URL {
        let url = root.appending(path: path), folder = url.appending(path: contents)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try PropertyListSerialization.data(fromPropertyList: ["CFBundleIdentifier": id, "CFBundlePackageType": "APPL"].merging(info) { $1 }, format: .binary, options: 0)
            .write(to: folder.appending(path: "Info.plist"))
        return url
    }
    private func listed(_ path: String = "") -> [String] { disk.list(root.appending(path: path).path).map { String($0.path.dropFirst(root.path.count + 1)) } }

    @Test func 只列应用包_不进包里_隐藏的跳过_子文件夹最多两层() throws {
        try app("甲.app"); try app("甲.app/Contents/Helpers/内部.app"); try app(".藏.app"); try app(".藏/乙.app")
        try app("一/丙.app"); try app("一/二/丁.app"); try app("一/二/三/戊.app"); try app("文稿.bundle/己.app")
        try Data().write(to: root.appending(path: "说明.txt"))
        #expect(Set(listed()) == ["甲.app", "一/丙.app", "一/二/丁.app"])
        #expect(listed("甲.app") == ["甲.app"] && listed("没有这个目录").isEmpty)
    }
    @Test func 指向应用的链接照样列_认得是同一份() throws {
        // 与系统里的 Safari 一样：链接自己带隐藏标志，本体在别处。
        let real = try app("库/甲.app", id: "a"), link = root.appending(path: "应用/甲.app")
        try FileManager.default.createDirectory(at: link.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: real)
        #expect(lchflags(link.path, UInt32(UF_HIDDEN)) == 0)
        try FileManager.default.createSymbolicLink(at: root.appending(path: "应用/断.app"), withDestinationURL: root.appending(path: "没有.app"))
        let found = disk.list(root.appending(path: "应用").path)
        #expect(found.map(\.path) == [link.path] && found.map(\.real) == [real.path] && disk.read(link.path)?.bundleID == "a")
    }
    @Test func 文件夹本身是链接时照样列_路径还是原来的写法_里面的目录链接不跟() throws {
        let real = try app("外置/甲.app", id: "a"), link = root.appending(path: "应用")
        try app("外置/工具/乙.app"); try app("别处/丙.app")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: root.appending(path: "外置"))
        try FileManager.default.createSymbolicLink(at: root.appending(path: "外置/别处"), withDestinationURL: root.appending(path: "别处"))
        #expect(Set(listed("应用")) == ["应用/甲.app", "应用/工具/乙.app"])
        #expect(disk.list(link.path).first { $0.path.hasSuffix("甲.app") }?.real == real.path)
    }
    @Test func 读出名称_版本与包标识_原处换了一份看得出来() throws {
        let url = try app("流水账.app", id: "ledger", info: ["CFBundleShortVersionString": "2.4.1", "CFBundleName": "Ledger", "CFBundleDisplayName": "Ledger Pro"])
        #expect(disk.read(url.path) == AppInfo(bundleID: "ledger", version: "2.4.1", name: "流水账", others: ["流水账", "Ledger Pro", "Ledger"]))
        try FileManager.default.removeItem(at: url)
        #expect(disk.read(url.path) == nil)
        try app("流水账.app", id: "other")
        #expect(disk.read(url.path)?.bundleID == "other")
        try app("手机.app", id: "phone", contents: "WrappedBundle")
        #expect(disk.read(root.appending(path: "手机.app").path)?.bundleID == "phone")
    }
    @Test func 应用文件夹的名称与位置() {
        let all = AppFolder.all(adding: ["/Work/工具", "/Volumes/盘"], disk: FakeAppFolders())
        #expect(all.map(\.title) == ["系统", "应用程序", "个人 / 应用程序", "Work / 工具", "盘"] && all.map(\.isFixed) == [true, true, true, false, false])
        let shared = all[1]
        #expect(shared.place(of: "/Applications/甲.app", disk: FakeAppFolders()) == "应用程序" && shared.place(of: "/Applications/一/二/甲.app", disk: FakeAppFolders()) == "应用程序 / 一 / 二")
        #expect(shared.place(of: "/Applications/一/二/三/甲.app", disk: FakeAppFolders()) == nil && shared.place(of: "/ApplicationsX/甲.app", disk: FakeAppFolders()) == nil)
        #expect(all[0].place(of: "/System/Library/CoreServices/Finder.app", disk: FakeAppFolders()) == "系统")
    }
}
