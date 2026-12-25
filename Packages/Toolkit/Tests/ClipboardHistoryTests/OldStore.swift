@testable import ClipboardHistory
import CryptoKit
import Foundation

/// 版本 1 的库，照旧版「一下」的样子造。建表语句是抄来的，不引用现在的代码：那边会变，用户盘上的不会。
struct OldStore {
    let file: URL
    init(in folder: URL) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        file = folder.appending(path: "history.sqlite")
        try Database(file).execute("""
            PRAGMA journal_mode = WAL; PRAGMA secure_delete = ON; PRAGMA foreign_keys = ON;
            BEGIN IMMEDIATE;
            CREATE TABLE IF NOT EXISTS entry(
              id INTEGER PRIMARY KEY AUTOINCREMENT, kind INTEGER NOT NULL, hash BLOB NOT NULL,
              title TEXT NOT NULL, search TEXT NOT NULL, body TEXT, bytes INTEGER NOT NULL,
              copied_at REAL NOT NULL, created_at REAL NOT NULL, favorite INTEGER NOT NULL DEFAULT 0,
              width INTEGER, height INTEGER, ext TEXT, UNIQUE(kind, hash));
            CREATE INDEX IF NOT EXISTS entry_time ON entry(copied_at DESC);
            CREATE TABLE IF NOT EXISTS rich(
              entry_id INTEGER REFERENCES entry(id) ON DELETE CASCADE, type TEXT, data BLOB, PRIMARY KEY(entry_id, type));
            CREATE TABLE IF NOT EXISTS file(
              entry_id INTEGER REFERENCES entry(id) ON DELETE CASCADE, position INTEGER, path TEXT, name TEXT, PRIMARY KEY(entry_id, position));
            PRAGMA user_version = 1;
            COMMIT;
            """)
    }
    /// 一条文字，几天前复制的。
    func add(_ text: String, daysAgo: Double, from now: Date, favorite: Bool = false) throws {
        let time = Database.Value.real((now - daysAgo * 86400).timeIntervalSince1970)
        try Database(file).run("INSERT INTO entry(kind, hash, title, search, body, bytes, copied_at, created_at, favorite) VALUES(1,?,?,?,?,?,?,?,?)",
                               .blob(Data(SHA256.hash(data: Data(text.utf8)))), .text(text), .text(text), .text(text), .int(Int64(text.utf8.count)), time, time, .int(favorite ? 1 : 0))
    }
    /// 占住新表的名字，这个库就升不上去。
    func block() throws { try Database(file).execute("CREATE TABLE policy(x)") }
    func unblock() throws { try Database(file).execute("DROP TABLE policy") }
}
