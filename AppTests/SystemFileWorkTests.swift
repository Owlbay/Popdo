import AppKit
import CapabilityAccess
import Contracts
import Foundation
@testable import MacToolkit
import Synchronization
import Testing

/// 只记录，不碰任何应用、菜单与剪贴板。
@MainActor private final class Reception: WorkDesk {
    var all: [URL] = [], usual: URL?, terminal: URL?, canShowInfo = true, hasWindow = true, failsToOpen = false
    private(set) var opened: [[URL]] = [], shown: [URL] = [], shared: [URL] = []
    /// 用户关掉分享菜单。
    var closeMenu: (() -> Void)?
    func applications(toOpen file: URL) -> (all: [URL], usual: URL?) { (all, usual) }
    func application(_ bundleID: String) -> URL? { bundleID == "com.apple.Terminal" ? terminal : nil }
    func open(_ item: URL, with application: URL) async throws {
        if failsToOpen { throw CocoaError(.fileReadUnknown) }
        opened.append([item, application])
    }
    func showInfo(_ file: URL) -> Bool { shown.append(file); return canShowInfo }
    func share(_ file: URL) async -> Bool {
        guard hasWindow else { return false }
        shared.append(file)
        let (closed, close) = AsyncStream<Void>.makeStream()
        closeMenu = { close.yield() }
        for await _ in closed { break }
        closeMenu = nil
        return true
    }
}

/// 自己建的磁盘映像，不在访达里显示，用完卸载并删掉。
private final class DiskImage {
    let file: URL, mount: URL
    init(_ folder: URL, _ format: String) throws {
        let id = UUID().uuidString.prefix(8)
        file = folder.appending(path: "\(id).dmg"); mount = folder.appending(path: "盘\(id)")
        try FileManager.default.createDirectory(at: mount, withIntermediateDirectories: true)
        try Self.run("create", "-size", "24m", "-fs", format, "-volname", "T06\(id)", file.path)
        try attach()
    }
    func attach(readOnly: Bool = false) throws { try Self.run(["attach", "-nobrowse", "-noautoopen", "-mountpoint", mount.path] + (readOnly ? ["-readonly"] : []) + [file.path]) }
    func detach() { try? Self.run("detach", "-force", mount.path) }
    deinit { detach(); try? FileManager.default.removeItem(at: file) }
    private static func run(_ arguments: String...) throws { try run(arguments) }
    private static func run(_ arguments: [String]) throws {
        let process = Process()
        process.executableURL = URL(filePath: "/usr/bin/hdiutil"); process.arguments = arguments + ["-quiet"]
        try process.run(); process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw CocoaError(.fileWriteUnknown, userInfo: [NSDebugDescriptionErrorKey: arguments.joined(separator: " ")]) }
    }
}

private func mark(_ url: URL, _ value: String, _ name: String = "com.example.note") { _ = Data(value.utf8).withUnsafeBytes { setxattr(url.path, name, $0.baseAddress, $0.count, 0, XATTR_NOFOLLOW) } }
private func marked(_ url: URL, _ name: String = "com.example.note") -> String? {
    var bytes = [UInt8](repeating: 0, count: 256)
    let size = getxattr(url.path, name, &bytes, 256, 0, XATTR_NOFOLLOW)
    return size < 0 ? nil : String(decoding: bytes.prefix(size), as: UTF8.self)
}

/// 真的动磁盘，但只在自己的临时目录与自己建的磁盘映像里。废纸篓一律是替身：移到临时目录里的一个文件夹。
@MainActor @Suite final class 文件操作 {
    private let folder = URL(filePath: realpath(temporaryFolder().path, nil).map { defer { free($0) }; return String(cString: $0) }!), ledger = Ledger(), desk = Reception()
    private let bin: URL, manager = FileManager.default
    private var lease: (owner: Owner, end: @Sendable () -> Void)
    init() throws {
        bin = folder.appending(path: "废纸篓替身")
        lease = ledger.hostLease()
        try manager.createDirectory(at: bin, withIntermediateDirectories: true)
    }
    deinit { try? FileManager.default.removeItem(at: folder) }

    private var steps: DiskSteps {
        var steps = DiskSteps()
        steps.trash = { [bin] in
            // 与系统的一样，里面已有同名的就换个名称。
            var place = bin.appending(path: $0.lastPathComponent)
            if FileManager.default.fileExists(atPath: place.path) { place = bin.appending(path: "\($0.lastPathComponent) \(UUID().uuidString)") }
            try FileManager.default.moveItem(at: $0, to: place)
            return place
        }
        return steps
    }
    private func work(_ change: (inout DiskSteps) -> Void = { _ in }) -> any FileWork {
        var steps = steps
        change(&steps)
        return SystemFileWork(desk: desk, steps: steps).service(for: lease.owner)
    }
    @discardableResult private func write(_ path: String, _ text: String = "内容", in place: URL? = nil) throws -> URL {
        let url = (place ?? folder).appending(path: path)
        try manager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
        return url
    }
    private func read(_ url: URL) -> String? { try? String(contentsOf: url, encoding: .utf8) }
    private func stamp(_ url: URL) throws -> FileStamp { try #require(FileStamp(at: url)) }
    /// 里面的全部名称，含隐藏的：没清掉的半份也会列出来。
    private func names(_ url: URL) throws -> [String] { try manager.contentsOfDirectory(atPath: url.path).filter { !$0.hasPrefix("._") && $0 != ".fseventsd" && $0 != ".Trashes" }.sorted() }
    /// 一棵有文件夹、只读文件、链接与扩展属性的树。
    private func tree(_ name: String, in place: URL? = nil) throws -> URL {
        let root = (place ?? folder).appending(path: name)
        try write("里/报价.txt", "一", in: root)
        try write("脚本.sh", "二", in: root)
        try manager.setAttributes([.posixPermissions: 0o750], ofItemAtPath: root.appending(path: "脚本.sh").path)
        try manager.createSymbolicLink(atPath: root.appending(path: "链接").path, withDestinationPath: "里/报价.txt")
        try manager.createSymbolicLink(atPath: root.appending(path: "断的").path, withDestinationPath: "/没有/这个")
        for (path, value) in [("", "根"), ("里", "夹"), ("里/报价.txt", "文"), ("链接", "链")] { mark(root.appending(path: path), value) }
        return root
    }
    private func expectTree(_ root: URL, sourceLocation: SourceLocation = #_sourceLocation) throws {
        #expect(try names(root) == ["断的", "脚本.sh", "里", "链接"].sorted(), sourceLocation: sourceLocation)
        #expect(read(root.appending(path: "里/报价.txt")) == "一" && read(root.appending(path: "脚本.sh")) == "二", sourceLocation: sourceLocation)
        #expect(try manager.destinationOfSymbolicLink(atPath: root.appending(path: "链接").path) == "里/报价.txt", sourceLocation: sourceLocation)
        #expect(try manager.destinationOfSymbolicLink(atPath: root.appending(path: "断的").path) == "/没有/这个", sourceLocation: sourceLocation)
        #expect(["", "里", "里/报价.txt", "链接"].map { marked(root.appending(path: $0)) } == ["根", "夹", "文", "链"], sourceLocation: sourceLocation)
    }

    // MARK: 不覆盖

    @Test func 移动与改名_撤销后回到原处_还是同一个() async throws {
        let root = try tree("合同"), file = try stamp(root), new = folder.appending(path: "2026 合同")
        let moved = try await work().move(file, to: new)
        #expect(moved.original == nil && moved.file == FileStamp(url: new, device: file.device, inode: file.inode) && !manager.fileExists(atPath: root.path))
        #expect(try await work().move(moved.file, to: root).file == file)
        try expectTree(root)
        #expect(ledger.entries().isEmpty)
    }

    @Test func 同名时停下_两边都不动() async throws {
        let a = try write("a.txt", "甲"), b = try write("b.txt", "乙"), taken = ActionError.failed(.file, "「\(manager.displayName(atPath: folder.path))」里已有同名文件")
        await #expect(throws: taken) { try await work().move(stamp(a), to: b) }
        await #expect(throws: taken) { try await work().copy(stamp(a), to: b) }
        await #expect(throws: taken) { try await work().copy(stamp(a), to: a) }
        await #expect(throws: ActionError.failed(.file, "「a.txt」已经在这里了")) { try await work().move(stamp(a), to: a) }
        // 事先看的时候还没有，复制途中才冒出来的，也不覆盖。
        let c = folder.appending(path: "c.txt"), copy = steps.copy
        await #expect(throws: taken) {
            try await work { $0.copy = { try? Data("丙".utf8).write(to: c); return copy($0, $1, $2) } }.copy(stamp(a), to: c)
        }
        #expect(read(a) == "甲" && read(b) == "乙" && read(c) == "丙")
        #expect(try names(folder) == ["a.txt", "b.txt", "c.txt", "废纸篓替身"].sorted())
    }

    @Test func 只改大小写能成() async throws {
        let a = try write("Report.txt"), dir = try tree("Folder")
        _ = try await work().move(stamp(a), to: folder.appending(path: "report.txt"))
        _ = try await work().move(stamp(dir), to: folder.appending(path: "folder"))
        #expect(try names(folder) == ["folder", "report.txt", "废纸篓替身"].sorted())
        // 不支持「目标存在就失败」的卷上也一样。
        _ = try await work { $0.place = { _, _ in ENOTSUP } }.move(stamp(folder.appending(path: "report.txt")), to: folder.appending(path: "REPORT.txt"))
        #expect(try names(folder) == ["folder", "REPORT.txt", "废纸篓替身"].sorted())
    }

    @Test func 卷不支持时先占位再换进去_不覆盖_占位不留下() async throws {
        let old = work { $0.place = { _, _ in ENOTSUP } }, a = try write("a", "甲"), b = try write("b", "乙"), root = try tree("树"), full = try tree("满")
        await #expect(throws: ActionError.self) { try await old.move(stamp(a), to: b) }
        await #expect(throws: ActionError.self) { try await old.move(stamp(root), to: full) }
        try manager.createDirectory(at: folder.appending(path: "空"), withIntermediateDirectories: true)
        let empty = try stamp(folder.appending(path: "空"))
        await #expect(throws: ActionError.self) { try await old.move(stamp(root), to: empty.url) }     // 空文件夹也是别人的，系统的改名会直接换掉它
        #expect(read(a) == "甲" && read(b) == "乙" && FileStamp(at: empty.url) == empty)
        let file = try stamp(a), dir = try stamp(root)
        #expect(try await old.move(file, to: folder.appending(path: "c")).file.inode == file.inode)
        #expect(try await old.move(dir, to: folder.appending(path: "枝")).file.inode == dir.inode)
        _ = try await old.copy(stamp(folder.appending(path: "枝")), to: folder.appending(path: "叶"))
        try expectTree(folder.appending(path: "枝")); try expectTree(folder.appending(path: "叶"))
        #expect(try names(folder) == ["b", "c", "叶", "废纸篓替身", "枝", "满", "空"].sorted())
        // 占了位却换不进去：只收回自己占的那个。
        let stuck = work { $0.place = { _, _ in ENOTSUP }; $0.replace = { _, _ in EIO } }
        await #expect(throws: ActionError.failed(.file, "没能移动「b」")) { try await stuck.move(stamp(b), to: folder.appending(path: "d")) }
        await #expect(throws: ActionError.failed(.file, "没能移动「枝」")) { try await stuck.move(stamp(folder.appending(path: "枝")), to: folder.appending(path: "d")) }
        // 占位在换进去的当口被别人写了东西：那就不是自己的了，不删。
        let taken = folder.appending(path: "e")
        let raced = work { $0.place = { _, _ in ENOTSUP }; $0.replace = { _, to in try? Data("别人的".utf8).write(to: URL(filePath: to)); return EIO } }
        await #expect(throws: ActionError.self) { try await raced.move(stamp(b), to: taken) }
        #expect(read(taken) == "别人的" && read(b) == "乙" && !manager.fileExists(atPath: folder.appending(path: "d").path))
    }

    /// exFAT 真的不支持「目标存在就失败」，扩展属性拆成旁边的「._名称」。
    @Test func 真的exFAT盘_同名不覆盖_大小写能改_来回复制不丢东西() async throws {
        let disk = try DiskImage(folder, "ExFAT"), a = try write("a.txt", "甲", in: disk.mount), b = try write("b.txt", "乙", in: disk.mount), c = disk.mount.appending(path: "c.txt")
        #expect(DiskSteps().place(a.path, c.path) == ENOTSUP)
        await #expect(throws: ActionError.self) { try await work().move(stamp(a), to: b) }
        #expect(read(a) == "甲" && read(b) == "乙")
        _ = try await work().move(stamp(a), to: c)
        _ = try await work().move(stamp(c), to: disk.mount.appending(path: "C.txt"))
        #expect(try names(disk.mount) == ["C.txt", "b.txt"] && read(c) == "甲")

        let root = try tree("合同"), out = disk.mount.appending(path: "合同"), back = folder.appending(path: "回来")
        _ = try await work().copy(stamp(root), to: out)
        try expectTree(out)
        _ = try await work().move(stamp(out), to: disk.mount.appending(path: "改名"))
        _ = try await work().copy(stamp(disk.mount.appending(path: "改名")), to: back)
        try expectTree(back)
        #expect(try everything(back).allSatisfy { !$0.contains("._") })
        // 复制到一半也停得下来：正在写的那一个由系统回头来问。
        let stop = Stop(); stop.stop()
        #expect(DiskSteps().copy(b.path, folder.appending(path: "停").path, stop) != 0)
    }

    /// 里面的全部名称，连「._」开头的。`FileManager` 的几种列法都会漏掉它们，所以交给 `find`。
    private func everything(_ url: URL) throws -> [String] {
        let find = Process(), pipe = Pipe()
        find.executableURL = URL(filePath: "/usr/bin/find"); find.arguments = [url.path, "-mindepth", "1"]; find.standardOutput = pipe
        try find.run()
        let text = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        find.waitUntilExit()
        return text.split(separator: "\n").map { String($0.dropFirst(url.path.count + 1)) }.sorted()
    }

    @Test func 点下划线开头的也是用户的文件_复制与跨磁盘移动都不漏() async throws {
        let disk = try DiskImage(folder, "APFS"), root = folder.appending(path: "合同"), copy = folder.appending(path: "副本"), out = disk.mount.appending(path: "合同")
        for (path, text) in [("普通", "主"), ("._普通", "配"), ("里/._单独", "单")] { try write(path, text, in: root) }
        mark(root.appending(path: "里/._单独"), "备注")
        func expectAll(_ place: URL, sourceLocation: SourceLocation = #_sourceLocation) throws {
            #expect(try everything(place) == ["._普通", "普通", "里", "里/._单独"].sorted(), sourceLocation: sourceLocation)
            #expect(["普通", "._普通", "里/._单独"].map { read(place.appending(path: $0)) } == ["主", "配", "单"] && marked(place.appending(path: "里/._单独")) == "备注", sourceLocation: sourceLocation)
        }
        _ = try await work().copy(stamp(root), to: copy)
        try expectAll(copy)
        #expect(try await work().move(stamp(root), to: out).original == nil)
        try expectAll(out); try expectAll(bin.appending(path: "合同"))
    }

    /// 这种盘自己要用「._名称」：是系统拆出来的就不多抄一份，是用户的就不能丢，放不下时停下说明。
    @Test func 真的exFAT盘_点下划线开头的不丢也不多出来() async throws {
        let disk = try DiskImage(folder, "ExFAT"), mount = disk.mount, before = Set(try everything(mount))
        let pair = folder.appending(path: "一对"), alone = folder.appending(path: "单个")
        try write("里/Readme", "主", in: pair); try write("里/._readme", "配", in: pair); try write("._单独", "单", in: alone); try write("普通", "主", in: alone)
        let clash = ActionError.failed(.file, "这个磁盘不能同时存下「readme」和「._readme」")
        await #expect(throws: clash) { try await work().copy(stamp(pair), to: mount.appending(path: "一对")) }
        await #expect(throws: clash) { try await work().move(stamp(pair), to: mount.appending(path: "一对")) }
        #expect(try Set(everything(mount)) == before && read(pair.appending(path: "里/._readme")) == "配")   // 不留半份，也不留它的「._」

        // 没有主文件的那一个：来回都在，拆出来的不跟着回来。
        mark(alone.appending(path: "普通"), "备注")
        let out = mount.appending(path: "单个"), back = folder.appending(path: "回来")
        _ = try await work().copy(stamp(alone), to: out)
        #expect(try everything(out).contains("._普通") && read(out.appending(path: "._单独")) == "单")
        _ = try await work().move(stamp(out), to: back)
        #expect(try everything(back) == ["._单独", "普通"].sorted() && read(back.appending(path: "._单独")) == "单" && marked(back.appending(path: "普通")) == "备注")

        // 盘上名称像、却不是系统拆出来的：文件夹照样带走；文件会让系统读不了主文件，停下，两份都不动。
        let mine = mount.appending(path: "我的"), taken = folder.appending(path: "带走"), note = mine.appending(path: "._笔记")
        try write("._夹/a", "里面的", in: mine); try write("夹", "主", in: mine)
        _ = try await work().copy(stamp(mine), to: taken)
        #expect(read(taken.appending(path: "._夹/a")) == "里面的" && read(taken.appending(path: "夹")) == "主")
        try write("笔记", "主", in: mine); try write("._笔记", "用户自己的", in: mine)                              // 先后不能换：系统写主文件时会改掉旁边那个
        await #expect(throws: ActionError.failed(.file, "没能移动「笔记」")) { try await work().move(stamp(mine), to: folder.appending(path: "带走2")) }
        #expect(read(note) == "用户自己的" && read(mine.appending(path: "笔记")) == "主" && !manager.fileExists(atPath: folder.appending(path: "带走2").path))
    }

    // MARK: 认得准才动

    @Test func 同一位置换成了别的文件_三样都不动它() async throws {
        let a = try write("a", "旧的"), old = try stamp(a)
        try manager.moveItem(at: a, to: folder.appending(path: "挪开"))
        try write("a", "新的")
        let changed = ActionError.failed(.file, "「a」已经不是原来那个了"), to = folder.appending(path: "b")
        await #expect(throws: changed) { try await work().move(old, to: to) }
        await #expect(throws: changed) { try await work().copy(old, to: to) }
        await #expect(throws: changed) { try await work().trash(old) }
        #expect(read(a) == "新的" && !manager.fileExists(atPath: to.path))
        try manager.removeItem(at: a)
        await #expect(throws: ActionError.failed(.file, "文件不在原处了")) { try await work().trash(old) }
        await #expect(throws: ActionError.failed(.file, "「没有」不在了")) { try await work().move(stamp(folder.appending(path: "挪开")), to: folder.appending(path: "没有/a")) }
    }

    @Test func 不能放进自己里面_经链接绕回来也不行() async throws {
        let root = try tree("合同"), link = folder.appending(path: "绕"), inside = ActionError.failed(.file, "不能放进它自己里面")
        try manager.createSymbolicLink(at: link, withDestinationURL: root.appending(path: "里"))
        for place in [root.appending(path: "副本"), root.appending(path: "里/副本"), link.appending(path: "副本"), folder.appending(path: "绕/../里/副本")] {
            await #expect(throws: inside) { try await work().copy(stamp(root), to: place) }
            await #expect(throws: inside) { try await work().move(stamp(root), to: place) }
        }
        try expectTree(root)
        #expect(try names(root.appending(path: "里")) == ["报价.txt"])
        // 名称只是开头相同的邻居不算。
        try manager.createDirectory(at: folder.appending(path: "合同2"), withIntermediateDirectories: true)
        _ = try await work().copy(stamp(root), to: folder.appending(path: "合同2/合同"))
        try expectTree(folder.appending(path: "合同2/合同"))
    }

    // MARK: 复制

    @Test func 复制带上内容_扩展属性_权限与时间_链接照链接复制() async throws {
        let root = try tree("合同"), copy = folder.appending(path: "副本"), day = Date(timeIntervalSince1970: 1_000_000_000)
        try manager.setAttributes([.creationDate: day, .modificationDate: day.addingTimeInterval(86400)], ofItemAtPath: root.appending(path: "里/报价.txt").path)
        try manager.setAttributes([.posixPermissions: 0o555, .modificationDate: day], ofItemAtPath: root.appending(path: "里").path)   // 只读的文件夹里面也要放得进去
        let new = try await work().copy(stamp(root), to: copy)
        #expect(try new == stamp(copy) && new.inode != stamp(root).inode)
        try expectTree(copy); try expectTree(root)
        for path in ["脚本.sh", "里", "里/报价.txt"] {
            let old = try manager.attributesOfItem(atPath: root.appending(path: path).path), new = try manager.attributesOfItem(atPath: copy.appending(path: path).path)
            #expect(old[.posixPermissions] as? Int == new[.posixPermissions] as? Int && old[.modificationDate] as? Date == new[.modificationDate] as? Date
                    && (path == "脚本.sh" || old[.creationDate] as? Date == new[.creationDate] as? Date), "\(path)")
        }
        // 单独一个链接：复制与移动的都是它自己，指着的文件不动。
        let link = root.appending(path: "链接")
        _ = try await work().copy(stamp(link), to: folder.appending(path: "链"))
        _ = try await work().move(stamp(folder.appending(path: "链")), to: folder.appending(path: "链2"))
        #expect(try manager.destinationOfSymbolicLink(atPath: folder.appending(path: "链2").path) == "里/报价.txt")
        for place in [root, copy] { try manager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: place.appending(path: "里").path) }
    }

    @Test func 指向文件夹的链接_改名移动复制与移到废纸篓都只动它自己() async throws {
        let root = try tree("合同"), kept = try stamp(root), link = folder.appending(path: "链"), place = folder.appending(path: "归档")
        try manager.createSymbolicLink(atPath: link.path, withDestinationPath: root.path); try manager.createDirectory(at: place, withIntermediateDirectories: true)
        let mine = try stamp(link); #expect(mine.inode != kept.inode)
        func target(_ url: URL) -> String? { try? manager.destinationOfSymbolicLink(atPath: url.path) }
        let renamed = try await work().move(mine, to: folder.appending(path: "链二")).file
        let moved = try await work().move(renamed, to: place.appending(path: "链")).file
        #expect(moved.inode == mine.inode && target(moved.url) == root.path && target(link) == nil)
        let copy = try await work().copy(moved, to: link); #expect(copy.inode != mine.inode && target(link) == root.path)
        for file in [moved, copy] { let gone = try await work().trash(file); #expect(gone.inode == file.inode && target(gone.url) == root.path && target(file.url) == nil) }
        #expect(try stamp(root) == kept); try expectTree(root)
    }

    @Test func 锁定的不移动不进废纸篓_复制后仍是锁定的() async throws {
        let a = try write("a"), locked = ActionError.failed(.file, "「a」已锁定"), copy = folder.appending(path: "b")
        chflags(a.path, UInt32(UF_IMMUTABLE)); defer { chflags(a.path, 0); chflags(copy.path, 0) }
        await #expect(throws: locked) { try await work().move(stamp(a), to: copy) }
        await #expect(throws: locked) { try await work().trash(stamp(a)) }
        _ = try await work().copy(stamp(a), to: copy)
        var info = Darwin.stat()
        #expect(lstat(copy.path, &info) == 0 && info.st_flags & UInt32(UF_IMMUTABLE) != 0 && read(copy) == "内容")
        #expect(try names(folder) == ["a", "b", "废纸篓替身"].sorted())
    }

    /// 「文稿」这类文件夹带着「不许删除」，照抄过来会挡住改名，也会挡住清理。
    @Test func 带着不许删除的权限也复制得成_失败时清得掉() async throws {
        let root = try tree("合同"), copy = folder.appending(path: "副本")
        func chmod(_ argument: String, _ url: URL) throws { let p = try Process.run(URL(filePath: "/bin/chmod"), arguments: [argument, "everyone deny delete", url.path]); p.waitUntilExit(); #expect(p.terminationStatus == 0) }
        try chmod("+a", root); try chmod("+a", root.appending(path: "里"))
        defer { for place in [root, copy] { try? chmod("-a", place); try? chmod("-a", place.appending(path: "里")) } }
        _ = try await work().copy(stamp(root), to: copy)
        try expectTree(copy)
        #expect(rename(copy.path, folder.appending(path: "挪").path) != 0)                                // 权限带过来了
        await #expect(throws: ActionError.self) { try await work { $0.place = { _, _ in EIO } }.copy(stamp(root), to: folder.appending(path: "副本2")) }
        #expect(try names(folder) == ["合同", "副本", "废纸篓替身"].sorted())
    }

    @Test func 盘存不下扩展属性_停下说明_不留半份() async throws {
        let a = try write("a"), b = folder.appending(path: "b"), copy = steps.copy
        mark(a, "备注")
        await #expect(throws: ActionError.failed(.file, "这个磁盘存不下「a」的附加信息")) {
            try await work { $0.copy = { from, to, stop in defer { removexattr(to, "com.example.note", 0) }; return copy(from, to, stop) } }.copy(stamp(a), to: b)
        }
        await #expect(throws: ActionError.failed(.file, "「a」没有复制完整")) {
            try await work { $0.copy = { from, to, stop in defer { truncate(to, 1) }; return copy(from, to, stop) } }.copy(stamp(a), to: b)
        }
        await #expect(throws: ActionError.failed(.diskFull, "磁盘空间不足，没有复制")) { try await work { $0.copy = { _, _, _ in ENOSPC } }.copy(stamp(a), to: b) }
        await #expect(throws: ActionError.failed(.file, "「a」太大，这个磁盘存不下")) { try await work { $0.copy = { _, _, _ in EFBIG } }.copy(stamp(a), to: b) }
        mkfifo(folder.appending(path: "管道").path, 0o600)
        await #expect(throws: ActionError.failed(.file, "「管道」不能复制")) { try await work().copy(stamp(folder.appending(path: "管道")), to: b) }
        #expect(try names(folder) == ["a", "废纸篓替身", "管道"].sorted())
    }

    @Test(arguments: ["换内容", "换成别的", "多一个", "少一个"]) func 源在途中变了就作废(_ how: String) async throws {
        let root = try tree("合同"), copy = steps.copy, file = root.appending(path: "里/报价.txt"), once = Mutex(false)
        let changing = work {
            $0.copy = { from, to, stop in
                let code = copy(from, to, stop)
                if from == file.path, !once.withLock({ was in defer { was = true }; return was }) {
                    switch how {
                    case "换内容": try? Data("二".utf8).write(to: file)
                    case "换成别的": rename(root.appending(path: "脚本.sh").path, file.path)
                    case "多一个": try? Data().write(to: root.appending(path: "里/新的"))
                    default: unlink(root.appending(path: "断的").path)
                    }
                }
                return code
            }
        }
        let failure = await #expect(throws: ActionError.self) { try await changing.copy(stamp(root), to: folder.appending(path: "副本")) }
        guard case .failed(.file, let text)? = failure else { Issue.record("应当说明原因"); return }
        #expect(text.hasSuffix("刚刚有变化，没有复制"))
        #expect(try names(folder) == ["合同", "废纸篓替身"].sorted() && ledger.entries().isEmpty)
    }

    @Test(arguments: [false, true]) func 中途取消或停用_不留半份(_ isRevoked: Bool) async throws {
        let root = try tree("合同"), copy = steps.copy, isHalfway = Mutex(false), go = DispatchSemaphore(value: 0)
        let file = try stamp(root), slow = work { $0.copy = { from, to, stop in
            let code = copy(from, to, stop)
            if !isHalfway.withLock({ was in defer { was = true }; return was }) { go.wait() }
            return code
        } }
        let copying = Task { () -> ActionError? in do throws(ActionError) { _ = try await slow.copy(file, to: folder.appending(path: "副本")); return nil } catch { return error } }
        #expect(await eventually { isHalfway.withLock { $0 } } && ledger.entries().count == 1)
        #expect(try names(folder).count == 3)                                                              // 半份在，名称是临时的
        if isRevoked { lease.end() } else { copying.cancel() }
        go.signal()
        #expect(await copying.value == (isRevoked ? .disabled(.host) : .cancelled))
        #expect(try names(folder) == ["合同", "废纸篓替身"].sorted() && ledger.entries().isEmpty)
        try expectTree(root)
        if isRevoked { await #expect(throws: ActionError.disabled(.host)) { try await slow.trash(file) } }
    }

    /// 放好之后才到的取消，不能把已经做成的说成没做：用户就没法撤销了。
    @Test func 已经移过去之后才取消_如实返回() async throws {
        let a = try write("a"), b = folder.appending(path: "b"), file = try stamp(a), isDone = Mutex(false), go = DispatchSemaphore(value: 0), place = steps.place
        let slow = work { $0.place = { from, to in let code = place(from, to); isDone.withLock { $0 = true }; go.wait(); return code } }
        let moving = Task { try await slow.move(file, to: b) }
        #expect(await eventually { isDone.withLock { $0 } })
        moving.cancel(); go.signal()
        #expect(try await moving.value.file.url == b && read(b) == "内容")
        let late = Task { withUnsafeCurrentTask { $0?.cancel() }; return try await work().move(stamp(b), to: a) }
        await #expect(throws: ActionError.cancelled) { try await late.value }
        #expect(read(b) == "内容")
    }

    // MARK: 跨磁盘

    @Test func 跨磁盘移动_原件进废纸篓_移不走时两份都在() async throws {
        let disk = try DiskImage(folder, "APFS"), root = try tree("合同"), out = disk.mount.appending(path: "合同")
        let moved = try await work().move(stamp(root), to: out)
        #expect(try moved == FileMove(file: stamp(out)) && !manager.fileExists(atPath: root.path))
        try expectTree(out); try expectTree(bin.appending(path: "合同"))
        #expect(try names(disk.mount) == ["合同"])

        let back = try await work().move(moved.file, to: root)                                             // 撤销也是一次移动
        #expect(back.original == nil); try expectTree(root)
        let file = try stamp(root), kept = try await work { $0.trash = { _ in throw CocoaError(.featureUnsupported) } }.move(file, to: out)
        #expect(try kept == FileMove(file: stamp(out), original: file))
        try expectTree(root); try expectTree(out)

        // 移到一半原件变了：作废，原件不动，目标那边不留东西。
        let a = try write("a", "甲"), copy = steps.copy
        await #expect(throws: ActionError.failed(.file, "「a」刚刚有变化，没有移动")) {
            try await work { $0.copy = { from, to, stop in defer { try? Data("乙".utf8).write(to: a) }; return copy(from, to, stop) } }.move(stamp(a), to: disk.mount.appending(path: "a"))
        }
        // 副本放好之后、原件移走之前变的：两份都留着。
        let place = steps.place, late = try await work { $0.place = { from, to in defer { try? Data("丙丙".utf8).write(to: a) }; return place(from, to) } }.move(stamp(a), to: disk.mount.appending(path: "a"))
        #expect(late.original != nil && read(a) == "丙丙" && read(late.file.url) == "乙")
        #expect(try names(disk.mount) == ["a", "合同"].sorted())
    }

    @Test func 源盘只读_移动后两份都在_改名说得出是只读() async throws {
        let disk = try DiskImage(folder, "HFS+"), a = try write("a", "甲", in: disk.mount)
        disk.detach(); try disk.attach(readOnly: true)
        let file = try stamp(a), moved = try await work().move(file, to: folder.appending(path: "a"))
        #expect(moved.original == file && read(moved.file.url) == "甲" && read(a) == "甲")
        let readOnly = ActionError.failed(.file, "「\(manager.displayName(atPath: disk.mount.path))」所在的磁盘是只读的")
        await #expect(throws: readOnly) { try await work().move(file, to: disk.mount.appending(path: "b")) }
        await #expect(throws: readOnly) { try await work().copy(moved.file, to: disk.mount.appending(path: "b")) }
        #expect(try names(disk.mount) == ["a"])
    }

    @Test func 没有权限_说清是哪个文件夹() async throws {
        let a = try write("甲夹/a"), locked = folder.appending(path: "乙夹"), root = try tree("合同"), to = folder.appending(path: "b")
        try manager.createDirectory(at: locked, withIntermediateDirectories: true)
        func set(_ mode: Int, _ url: URL) throws { try manager.setAttributes([.posixPermissions: mode], ofItemAtPath: url.path) }
        try set(0o555, locked)
        for run in [{ _ = try await self.work().move(self.stamp(a), to: locked.appending(path: "a")) }, { _ = try await self.work().copy(self.stamp(a), to: locked.appending(path: "a")) }] as [() async throws -> Void] {
            await #expect(throws: ActionError.failed(.file, "没有权限改动「乙夹」")) { try await run() }
        }
        try set(0o555, folder.appending(path: "甲夹"))
        await #expect(throws: ActionError.failed(.file, "没有权限改动「甲夹」")) { try await work().move(stamp(a), to: to) }
        await #expect(throws: ActionError.failed(.file, "没有权限改动「甲夹」")) { try await work().trash(stamp(a)) }
        try set(0, root.appending(path: "里"))
        await #expect(throws: ActionError.failed(.file, "没有权限读取「里」")) { try await work().copy(stamp(root), to: to) }
        try set(0o755, root.appending(path: "里")); try set(0, root.appending(path: "里/报价.txt"))
        await #expect(throws: ActionError.failed(.file, "没有权限读取「里」里的「报价.txt」")) { try await work().copy(stamp(root), to: to) }
        for place in [locked, folder.appending(path: "甲夹")] { try set(0o755, place) }
        #expect(try names(folder) == ["乙夹", "合同", "废纸篓替身", "甲夹"].sorted())
    }

    // MARK: 废纸篓

    @Test func 移到废纸篓_返回它在那里的位置_撤销回原处() async throws {
        let root = try tree("合同"), file = try stamp(root), gone = try await work().trash(file)
        #expect(gone == FileStamp(url: bin.appending(path: "合同"), device: file.device, inode: file.inode) && !manager.fileExists(atPath: root.path))
        #expect(try await work().move(gone, to: root).file == file)
        try expectTree(root)
        // 废纸篓里看不到时，仍凭原来的编号认。
        let hidden = try await work { $0.trash = { try FileManager.default.removeItem(at: $0); return URL(filePath: "/没有/合同") } }.trash(file)
        #expect(hidden == FileStamp(url: URL(filePath: "/没有/合同"), device: file.device, inode: file.inode))
        let a = try write("a")
        await #expect(throws: ActionError.failed(.file, "这个磁盘没有废纸篓")) { try await work { $0.trash = { _ in throw CocoaError(.featureUnsupported) } }.trash(stamp(a)) }
        await #expect(throws: ActionError.failed(.file, "没能把「a」移到废纸篓")) { try await work { $0.trash = { _ in throw CocoaError(.fileWriteUnknown) } }.trash(stamp(a)) }
        #expect(read(a) == "内容")
    }

    // MARK: 交给别的应用

    @Test func 打开方式_默认的在前且不重复() async throws {
        let a = try write("a.txt"), first = try write("编辑.app"), second = try write("预览.app"), work = work()
        desk.all = [second, first]; desk.usual = first
        #expect(work.applications(toOpen: a) == [first, second])
        desk.usual = nil
        #expect(work.applications(toOpen: a) == [second, first])
        try await work.open(a, with: first)
        #expect(desk.opened == [[a, first]])
        await #expect(throws: ActionError.failed(.file, "文件不在原处了")) { try await work.open(folder.appending(path: "没有"), with: first) }
        await #expect(throws: ActionError.failed(.file, "「没有.app」不在了")) { try await work.open(a, with: folder.appending(path: "没有.app")) }
        desk.failsToOpen = true
        await #expect(throws: ActionError.failed(.file, "打不开「a.txt」")) { try await work.open(a, with: first) }
        lease.end()
        #expect(work.applications(toOpen: a).isEmpty)
        await #expect(throws: ActionError.disabled(.host)) { try await work.open(a, with: first) }
    }

    @Test func 在终端打开_只交文件夹_没指定就用系统的() async throws {
        let a = try write("a.command"), mine = try write("我的终端.app"), terminal = try write("终端.app"), work = work()
        await #expect(throws: ActionError.failed(.file, "找不到「终端」")) { try await work.openTerminal(at: folder, with: nil) }
        desk.terminal = terminal
        try await work.openTerminal(at: folder, with: nil); try await work.openTerminal(at: folder, with: mine)
        #expect(desk.opened == [[folder, terminal], [folder, mine]])
        await #expect(throws: ActionError.failed(.file, "只能在终端打开文件夹")) { try await work.openTerminal(at: a, with: nil) }
        #expect(desk.opened.count == 2)
    }

    @Test func 显示简介与分享_菜单关掉才返回_停用时收起() async throws {
        let a = try write("a"), work = work()
        try await work.showInfo(a)
        desk.canShowInfo = false
        await #expect(throws: ActionError.failed(.file, "没有打开简介")) { try await work.showInfo(a) }
        #expect(desk.shown == [a, a])
        func share() -> Task<ActionError?, Never> { Task { do throws(ActionError) { try await work.share(a); return nil } catch { return error } } }
        let first = share()
        #expect(await eventually { desk.closeMenu != nil })
        desk.closeMenu?()
        #expect(await first.value == nil && desk.shared == [a])
        let cancelled = share()
        #expect(await eventually { desk.closeMenu != nil })
        cancelled.cancel()
        #expect(await cancelled.value == .cancelled && desk.closeMenu == nil)
        desk.hasWindow = false
        #expect(await share().value == .failed(.file, "没有打开分享菜单"))
        desk.hasWindow = true
        let left = share()
        #expect(await eventually { desk.closeMenu != nil })
        lease.end()
        #expect(await left.value == .cancelled && desk.closeMenu == nil)
    }

    @Test func 交给访达的剪贴板是自己建的_写着完整路径() {
        let file = folder.appending(path: "报价 单.txt"), board = SystemWorkDesk.board(for: file); defer { board.releaseGlobally() }
        #expect(board.name != .general && board.propertyList(forType: .init("NSFilenamesPboardType")) as? [String] == [file.path])
        #expect((board.readObjects(forClasses: [NSURL.self]) as? [URL])?.first?.path == file.path)
    }

    /// 只领取，不动手：身份先作废。
    @Test func 正式装配里领得到() async throws {
        let manifest = ComponentManifest(id: "guest", title: "用户", enabledByDefault: true, actions: [], optional: [Capability.fileWork.id]), a = try write("a")
        let app = Composition(shell: RecordingShell(), defaults: try #require(UserDefaults(suiteName: folder.appending(path: "defaults").path)), dataFolder: folder,
                              permissions: NoPermissions(), focus: FakeDesk().focus, registrations: [.hostDialogs], plugins: [PluginManifest(id: "test", title: "测试", components: [manifest])])
        let lease = app.ledger.hostLease(), work = try app.capabilities.context(for: lease.owner, manifest: manifest).service(.fileWork)
        #expect(!work.applications(toOpen: a).isEmpty)
        lease.end()
        await #expect(throws: ActionError.disabled(.host)) { try await work.trash(stamp(a)) }
        #expect(read(a) == "内容")
    }
}
