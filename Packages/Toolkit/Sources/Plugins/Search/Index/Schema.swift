import Foundation

/// 索引库的形状。只存名称与父子关系，目录改名、移动因此只改一行；没有正文，也不存完整路径。
enum Schema {
    static let version: Int64 = 1
    static let file = "index.sqlite"

    /// `entry.kind`。
    enum Kind { static let file: Int64 = 0, folder: Int64 = 1, link: Int64 = 2, /* 自己不列，如关了「应用包内部」时的应用、略过的缓存文件夹 */ passage: Int64 = 3 }
    /// `root.mode`：平时、首次扫描、重建。
    enum Mode { static let normal: Int64 = 0, scanning: Int64 = 1, rebuilding: Int64 = 2 }

    /// - `root.entry`：根目录自己那一行。0 表示没有：还没扫，或者它在另一个已添加的目录里、共用那边的行，用的时候按位置走过去。
    /// - `entry.tree`：属于哪个 `root`。负数是暂存，绝对值是卷：移走的目录在这里等着被认领，查询看不到。
    /// - `entry.parent`：0 表示它就是一棵树的根，-1 是暂存的最上面一行。
    /// - `entry.stem`：`fold` 去掉后缀后的长度，查「完全相同」时用。
    /// - `pass`：重建的轮次，单调递增。
    static let tables = [
        "create table volume(id integer primary key, key text not null unique, history text)",
        """
        create table root(id integer primary key, key text not null unique, volume integer not null, relative text not null, entry integer not null, inode integer not null,
                          last_event integer, mode integer not null, total integer, pass integer not null, count integer not null, checked_at real)
        """,
        """
        create table entry(id integer primary key, tree integer not null, parent integer not null, name text not null, fold text not null, py text not null, ini text not null,
                           stem integer not null, kind integer not null, inode integer not null, mtime integer not null, size integer not null, pass integer not null)
        """,
        "create index entry_child on entry(parent, name)",
        // 认领只对目录做。
        "create index entry_folder on entry(inode) where kind in (1, 3)",
        "create index entry_limbo on entry(tree) where tree < 0",
        // 待核对的目录。带着属于哪棵树：暂停着的积压再多，也不用一条条越过去。
        "create table pending(entry integer primary key, tree integer not null, deep integer not null, pass integer not null)",
        "create index pending_tree on pending(tree, entry)",
        "create table unreadable(entry integer primary key)",
        "create table meta(key text primary key, value text not null)",
    ]

    /// 打开并核对版本；没有就新建，旧的整库重来：索引是缓存，目录清单在偏好里。
    static func open(in folder: URL) throws -> Database {
        let place = folder.appending(path: file)
        let database = try Database(place)
        let found = try database.first("pragma user_version") { $0.int(0) } ?? 0
        if found > version { throw StoreFailure.newer }
        if found == version {
            _ = try prepared(database)
            try NameIndex.install(database)
            return database
        }
        if found > 0 { try erase(in: folder); return try open(in: folder) }
        try database.run("pragma auto_vacuum = incremental")
        _ = try prepared(database)
        try database.transaction {
            for table in tables { try database.run(table) }
            try database.run("pragma user_version = \(version)")
        }
        try NameIndex.install(database)
        return database
    }
    private static func prepared(_ database: Database) throws(StoreFailure) -> Database {
        try database.run("pragma journal_mode = wal")
        try database.run("pragma synchronous = normal")
        try database.run("pragma temp_store = memory")
        try database.run("create temp table moved(id integer primary key)")
        // 被内置规则略过的文件夹，各记着命中哪条；都是 `kind = 3`。后加的表：版本号一变，老索引就要整个重扫，所以不写进上面的清单，每次打开时补。
        try database.run("create table if not exists skipped(entry integer primary key, rule text not null)")
        return database
    }

    static func files(in folder: URL) -> [URL] { ["", "-wal", "-shm", ".bad"].map { folder.appending(path: file + $0) } }
    static func erase(in folder: URL) throws {
        for file in files(in: folder) where FileManager.default.fileExists(atPath: file.path) { try FileManager.default.removeItem(at: file) }
    }
    /// 损坏的留一份，等新的建成再删。
    static func setAside(in folder: URL) throws {
        let all = files(in: folder), manager = FileManager.default
        for file in [all[1], all[2], all[3]] where manager.fileExists(atPath: file.path) { try manager.removeItem(at: file) }
        if manager.fileExists(atPath: all[0].path) { try manager.moveItem(at: all[0], to: all[3]) }
    }
    static func bytes(in folder: URL) -> Int64 {
        files(in: folder).reduce(0) { $0 + ((try? FileManager.default.attributesOfItem(atPath: $1.path)[.size] as? Int64) ?? 0) }
    }
}

/// 根目录之间谁套着谁。位置都相对卷根，不带开头的斜杠。
enum Relative {
    static func isSameIgnoringCase(_ a: String, _ b: String) -> Bool { a.caseInsensitiveCompare(b) == .orderedSame }
    /// `inner` 在 `outer` 下面的各段；就是同一个目录时为空，不在里面是 nil。
    static func parts(_ inner: String, below outer: String) -> [String]? {
        if inner == outer { return [] }
        if outer.isEmpty { return inner.split(separator: "/").map(String.init) }
        guard inner.hasPrefix(outer + "/") else { return nil }
        return inner.dropFirst(outer.count + 1).split(separator: "/").map(String.init)
    }
    static func join(_ base: String, _ path: String) -> String { base.isEmpty || path.isEmpty ? base + path : base + "/" + path }
    /// 上一级在哪里，自己叫什么。卷根没有。
    static func split(_ relative: String) -> (parent: String, name: String)? {
        if relative.isEmpty { return nil }
        guard let slash = relative.lastIndex(of: "/") else { return ("", relative) }
        return (String(relative[..<slash]), String(relative[relative.index(after: slash)...]))
    }
}
extension Database {
    func child(_ name: String, of parent: Int64) throws(StoreFailure) -> Int64? {
        if let id = try first("select id from entry where parent = ? and name = ?", .int(parent), .text(name), read: { $0.int(0) }) { return id }
        // 同一个字可能有两种编码写法，盘上存的与给来的不一定一样。
        if name.utf8.allSatisfy({ $0 < 0x80 }) { return nil }
        return try all("select id, name from entry where parent = ?", .int(parent)) { ($0.int(0), $0.text(1)) }.first { $0.1 == name }?.0
    }
    func walk(from entry: Int64, _ names: [String]) throws(StoreFailure) -> Int64? {
        var current = entry
        for name in names { guard let next = try child(name, of: current) else { return nil }; current = next }
        return current
    }
}
