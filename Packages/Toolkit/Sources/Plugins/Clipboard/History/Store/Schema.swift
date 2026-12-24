/// 建表与迁移。
enum Schema {
    static let version: Int64 = 1

    static func prepare(_ database: Database) throws(StoreError) {
        // 先等锁再做别的。平时有 `Turn` 保证只有一处开着，这是兜底。
        try database.execute("PRAGMA busy_timeout = 2000; PRAGMA journal_mode = WAL; PRAGMA secure_delete = ON; PRAGMA foreign_keys = ON; PRAGMA cache_size = -512;")
        let found = try database.query("PRAGMA user_version", []) { $0.int(0) }.first ?? 0
        if found == version { return }
        // 来自更新版本的库不猜，按读不出处理。
        guard found == 0 else { throw .unreadable }
        try database.execute("""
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
            PRAGMA user_version = \(version);
            COMMIT;
            """)
    }
}
