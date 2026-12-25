/// 建表与迁移。
enum Schema {
    static let version: Int64 = 2

    /// 每一句前面都可能停下：从空库或版本 1 升上来是一个事务，要么全成，要么还是原样。
    private static func steps(from found: Int64, _ policy: Policy) -> [String] {
        let create = """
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
            """
        let fields = Policy.Field.allCases.map(\.rawValue)
        return (found == 0 ? [create] : []) + [
            // 只有一行。`unfinished`：改紧了上限，还没按它删完。
            "CREATE TABLE policy(id INTEGER PRIMARY KEY CHECK(id = 1), \(fields.map { $0 + " INTEGER" }.joined(separator: ", ")), unfinished INTEGER NOT NULL DEFAULT 0)",
            // 统计、到期与淘汰只读它，不碰正文。
            "CREATE INDEX entry_usage ON entry(kind, favorite, copied_at, bytes)",
            "INSERT INTO policy(id, \(fields.joined(separator: ", "))) VALUES(1, \(policy.stored.map(String.init).joined(separator: ", ")))",
            "PRAGMA user_version = \(version)",
        ]
    }

    /// - Parameters:
    ///   - seed: 建库或升级时写进去的策略。nil 是偏好没有或读不出来。
    ///   - step: 每一步之前调用，抛错就整个退回。
    static func prepare(_ database: Database, seed: Policy?, step: (Int) throws(StoreError) -> Void) throws(StoreError) {
        // 先等锁再做别的。平时有 `Turn` 保证只有一处开着，这是兜底。
        try database.execute("PRAGMA busy_timeout = 2000")
        let found = try database.query("PRAGMA user_version", []) { $0.int(0) }.first ?? 0
        // 来自更新版本的库不猜，按读不出处理。
        guard (0...version).contains(found) else { throw .unreadable }
        // 能归还空间要在建库前定下，设成 WAL 就晚了。
        if found == 0 { try database.execute("PRAGMA auto_vacuum = INCREMENTAL") }
        try database.execute("PRAGMA journal_mode = WAL; PRAGMA secure_delete = ON; PRAGMA foreign_keys = ON; PRAGMA cache_size = -512;")
        if found == version { return }
        let steps = steps(from: found, seed ?? (found == 0 ? Policy() : .formerMaximum))
        try database.execute("BEGIN IMMEDIATE")
        do throws(StoreError) {
            for (index, sql) in steps.enumerated() { try step(index); try database.execute(sql) }
            try step(steps.count)
            try database.execute("COMMIT")
        } catch {
            try? database.execute("ROLLBACK")
            throw error
        }
    }

    // MARK: 策略

    static func policy(in database: Database) throws(StoreError) -> Policy {
        let fields = Policy.Field.allCases
        let columns = fields.map { "CASE typeof(\($0.rawValue)) WHEN 'integer' THEN \($0.rawValue) END" }.joined(separator: ", ")
        let found = try database.query("SELECT \(columns) FROM policy") { row in fields.indices.map { row.optionalInt(Int32($0)) } }.first
        // 整行没了就不知道用户要留多久，按默认值会删错。
        guard let found else { throw .unreadable }
        let values = Dictionary(uniqueKeysWithValues: zip(fields, found))
        return Policy { values[$0] ?? nil }
    }
    static func save(_ policy: Policy, in database: Database) throws(StoreError) {
        _ = try database.query("UPDATE policy SET \(Policy.Field.allCases.map { $0.rawValue + " = ?" }.joined(separator: ", "))", policy.stored.map { .int(Int64($0)) }) { _ in () }
    }
}
