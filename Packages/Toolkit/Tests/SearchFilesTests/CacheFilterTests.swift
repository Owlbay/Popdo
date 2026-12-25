import Foundation
import SearchCommon
@testable import SearchFiles
import Testing

/// 系统搜索给的结果照内置规则过一遍。
@Suite struct 系统搜索略过开发缓存 {
    private static let home = URL.homeDirectory.path, work = home + "/Work", tag = "Signature: 8a477f597d28d172789f06886806bc55"
    private let disk = FakeDisk()
    /// 替身的磁盘不会自己补上级。
    private func put(_ path: String, _ text: String = "") {
        var folder = (path as NSString).deletingLastPathComponent
        while folder.count > Self.home.count { disk.put(folder, .found(FileFacts(kind: .folder))); folder = (folder as NSString).deletingLastPathComponent }
        disk.put(path, text: text)
    }
    private func filter(_ settings: FilesSettings = FilesSettings(), place: String? = nil, disk: FakeDisk? = nil, hasDisk: Bool = true) -> FileFilter {
        FileFilter(query: FileQuery(words: ["例"]), places: FilePlaces(settings, nil), excludes: ExcludeFilter(settings.excludes, off: settings.offCacheGroups), disk: hasDisk ? disk ?? self.disk : nil, place: place, inContents: false)
    }
    private func kept(_ filter: FileFilter, _ paths: String...) -> [String] {
        var filter = filter
        return paths.filter { filter.hit(file("\(Self.work)/\($0)")) != nil }
    }

    @Test func 旁边与里面的标志都认_dist第一层照收_没有标志的照列() {
        for path in ["甲/Cargo.toml", "甲/target/例.o", "甲/package.json", "甲/dist/例.dmg", "甲/dist/里/例.js", "乙/target/例.txt", "丙/随便/conda-meta/history", "丙/随便/例.py"] { put(Self.work + "/" + path) }
        put(Self.work + "/丁/例.a"); put(Self.work + "/丁/CACHEDIR.TAG", Self.tag); put(Self.work + "/戊/例.a"); put(Self.work + "/戊/CACHEDIR.TAG", "别的")
        #expect(kept(filter(), "甲/target/例.o", "甲/dist/例.dmg", "甲/dist/里/例.js", "乙/target/例.txt", "丙/随便/例.py", "丁/例.a", "戊/例.a") == ["甲/dist/例.dmg", "乙/target/例.txt", "戊/例.a"])
        #expect(disk.listed.isEmpty)   // 没有带星号的写法要排除，不列目录
        var settings = FilesSettings()
        settings.offCacheGroups = [.rust]
        #expect(kept(filter(settings), "甲/target/例.o", "甲/dist/里/例.js") == ["甲/target/例.o"])
        // 看不到盘：不知道，都不略过。
        #expect(kept(filter(hasDisk: false), "甲/target/例.o") == ["甲/target/例.o"])
    }
    @Test func 只在命中后要排除带星号的写法时才列一次_同一个文件夹只判一次() {
        put(Self.work + "/甲/ModuleCache.noindex/a"); put(Self.work + "/甲/例.o")
        put(Self.work + "/乙/ModuleCache.noindex/a"); put(Self.work + "/乙/例.o"); put(Self.work + "/乙/App.xcodeproj/a")
        var filter = filter()
        let hits = (0..<50).flatMap { index in ["甲", "乙"].compactMap { filter.hit(file("\(Self.work)/\($0)/例\(index).o"))?.path } }
        #expect(hits.count == 50 && hits.allSatisfy { $0.contains("/乙/") })
        #expect(disk.listed.sorted() == [Self.work + "/乙", Self.work + "/甲"].sorted())
        #expect(disk.looked.filter { $0 == Self.work + "/甲/CACHEDIR.TAG" }.count <= 1 && disk.looked.count < 60, "\(disk.looked.count)")
    }
    @Test func 单独添加的与限定在里面的_不套内置规则_用户自己的照样有效() {
        for path in ["甲/Cargo.toml", "甲/target/DerivedData/例.o", "甲/target/debug/build/index.html", "甲/target/debug/package.json", "甲/target/debug/build/例.o", "甲/target/node_modules/例.js"] { put(Self.work + "/" + path) }
        let paths = ["甲/target/DerivedData/例.o", "甲/target/debug/build/例.o", "甲/target/node_modules/例.js"]
        func kept(_ filter: FileFilter) -> [String] { var filter = filter; return paths.filter { filter.hit(file("\(Self.work)/\($0)")) != nil } }
        #expect(kept(filter()).isEmpty)
        var settings = FilesSettings()
        settings.roots = [RootRecord(title: "target", path: Self.work + "/甲/target", volume: "v", relative: "")]
        #expect(kept(filter(settings)) == [paths[0], paths[1]])
        #expect(kept(filter(place: Self.work + "/甲/target")) == [paths[0], paths[1]])
        #expect(kept(filter(place: Self.work + "/甲/target/debug")) == [paths[1]])   // 用户自己进了缓存文件夹，更深的也不套
        #expect(kept(filter(place: Self.work + "/甲")).isEmpty)
        settings.roots = [RootRecord(title: "包", path: Self.work + "/甲/target/node_modules", volume: "v", relative: "")]
        #expect(kept(filter(settings)) == [paths[2]])
        // 限定外层时，里面单独添加的照样算；限定的在它里面，还是从限定的算。
        settings.roots.append(RootRecord(title: "工作", path: Self.work, volume: "v", relative: ""))
        #expect(kept(filter(settings, place: Self.work)) == [paths[2]] && kept(filter(settings, place: Self.work + "/甲")) == [paths[2]])
        settings.roots[0].path = Self.work + "/甲/target/debug"   // 自己不是缓存，里面照套
        put(Self.work + "/甲/target/debug/例.txt")
        #expect(kept(filter(settings, place: Self.work)).isEmpty)
        #expect(self.kept(filter(settings, place: Self.work), "甲/target/debug", "甲/target/debug/例.txt", "甲/target/例.txt") == ["甲/target/debug/例.txt"])
        #expect(kept(filter(settings, place: Self.work + "/甲/target")) == [paths[0], paths[1]])   // 用户自己进了缓存文件夹
    }
    @Test func 云端没下载的文件夹不看里面_当普通的() {
        put(Self.work + "/甲/DerivedData/例.o")
        disk.put(Self.work + "/甲/DerivedData", .found(FileFacts(kind: .folder, isPlaceholder: true)))
        #expect(kept(filter(), "甲/DerivedData/例.o") == ["甲/DerivedData/例.o"])
        #expect(!disk.looked.contains { $0.hasPrefix(Self.work + "/甲/DerivedData/") } && disk.listed.isEmpty)
    }
    @Test func 真的磁盘_开头只读普通文件_不跟链接_列一层名称() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "SearchHead-\(UUID().uuidString)"), disk = SystemFileDisk()
        try FileManager.default.createDirectory(at: folder.appending(path: "里"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try Data(Self.tag.utf8).write(to: folder.appending(path: "真的"))
        try FileManager.default.createSymbolicLink(at: folder.appending(path: "链接"), withDestinationURL: folder.appending(path: "真的"))
        mkfifo(folder.path + "/管道", 0o644)
        #expect(disk.head(folder.path + "/真的", 10) == Data(Self.tag.utf8.prefix(10)) && disk.head(folder.path + "/真的", 500) == Data(Self.tag.utf8))
        #expect(disk.head(folder.path + "/链接", 10) == Data() && disk.head(folder.path + "/里", 10) == Data() && disk.head(folder.path + "/管道", 10) == Data() && disk.head(folder.path + "/没有", 10) == nil)
        #expect(disk.names(in: folder.path).map(Set.init) == ["里", "真的", "链接", "管道"] && disk.names(in: folder.path + "/没有") == nil)
    }
}
