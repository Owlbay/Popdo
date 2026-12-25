import Foundation
import SQLite3

/// 索引库打不开、写不进去的原因。
enum StoreFailure: Error, Equatable {
    case full, corrupt, interrupted
    /// 库是更新的版本写的，不认识。
    case newer
    case other(Int32)
    init(_ code: Int32) {
        self = switch code & 0xFF {
        case SQLITE_FULL: .full
        case SQLITE_CORRUPT, SQLITE_NOTADB: .corrupt
        case SQLITE_INTERRUPT: .interrupted
        default: .other(code)
        }
    }
}

/// 系统 SQLite 的一层薄壳。一条连接只在一个 actor 里用，不能传出去。
final class Database {
    enum Value: ExpressibleByIntegerLiteral, ExpressibleByStringLiteral {
        case int(Int64), text(String), null
        init(integerLiteral value: Int64) { self = .int(value) }
        init(stringLiteral value: String) { self = .text(value) }
        static func flag(_ value: Bool) -> Value { .int(value ? 1 : 0) }
        static func optional(_ value: Int64?) -> Value { value.map(Value.int) ?? .null }
    }
    struct Row {
        fileprivate let statement: OpaquePointer
        func int(_ column: Int32) -> Int64 { sqlite3_column_int64(statement, column) }
        func optional(_ column: Int32) -> Int64? { sqlite3_column_type(statement, column) == SQLITE_NULL ? nil : int(column) }
        func text(_ column: Int32) -> String { sqlite3_column_text(statement, column).map { String(cString: $0) } ?? "" }
    }

    private let handle: OpaquePointer
    private var statements: [String: OpaquePointer] = [:]

    /// - Parameter reading: 只查。没有这个文件就抛错，不新建。
    init(_ file: URL, reading: Bool = false) throws(StoreFailure) {
        var opened: OpaquePointer?
        // 只读的也按读写打开：预写日志要写共享内存那个文件；真正的只读由下面的 `query_only` 保证。
        let code = sqlite3_open_v2(file.path, &opened, SQLITE_OPEN_READWRITE | SQLITE_OPEN_NOMUTEX | (reading ? 0 : SQLITE_OPEN_CREATE), nil)
        guard code == SQLITE_OK, let opened else { sqlite3_close_v2(opened); throw StoreFailure(code) }
        handle = opened
        sqlite3_extended_result_codes(handle, 1)
        sqlite3_busy_timeout(handle, 2000)
        try run("pragma cache_size = \(reading ? -4096 : -8192)")
        if reading { try run("pragma query_only = 1") }
    }
    deinit {
        for statement in statements.values { sqlite3_finalize(statement) }
        sqlite3_close_v2(handle)
    }

    private func statement(_ sql: String, _ values: [Value]) throws(StoreFailure) -> OpaquePointer {
        let statement: OpaquePointer
        if let known = statements[sql] { statement = known } else {
            var made: OpaquePointer?
            let code = sqlite3_prepare_v3(handle, sql, -1, UInt32(SQLITE_PREPARE_PERSISTENT), &made, nil)
            guard code == SQLITE_OK, let made else { throw StoreFailure(code) }
            statements[sql] = made
            statement = made
        }
        for (index, value) in values.enumerated() {
            let place = Int32(index + 1)
            switch value {
            case .int(let number): sqlite3_bind_int64(statement, place, number)
            case .text(let text): sqlite3_bind_text(statement, place, text, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))   // -1：由 SQLite 自己复制一份
            case .null: sqlite3_bind_null(statement, place)
            }
        }
        return statement
    }
    /// 逐行交给 `body`，返回假就停。`body` 里不能再用同一句。
    func each(_ sql: String, _ values: Value..., body: (Row) throws -> Bool) throws { try each(sql, values, body: body) }
    func each(_ sql: String, _ values: [Value], body: (Row) throws -> Bool) throws {
        let statement = try statement(sql, values)
        defer { sqlite3_reset(statement) }
        while true {
            let code = sqlite3_step(statement)
            if code == SQLITE_DONE { return }
            guard code == SQLITE_ROW else { throw StoreFailure(code) }
            if try !body(Row(statement: statement)) { return }
        }
    }
    func all<T>(_ sql: String, _ values: Value..., read: (Row) -> T) throws(StoreFailure) -> [T] {
        var found: [T] = []
        do { try each(sql, values) { found.append(read($0)); return true } } catch { throw error as? StoreFailure ?? .other(-1) }
        return found
    }
    func first<T>(_ sql: String, _ values: Value..., read: (Row) -> T) throws(StoreFailure) -> T? {
        var found: T?
        do { try each(sql, values) { found = read($0); return false } } catch { throw error as? StoreFailure ?? .other(-1) }
        return found
    }
    /// 返回改了几行。
    @discardableResult func run(_ sql: String, _ values: Value...) throws(StoreFailure) -> Int {
        let statement = try statement(sql, values)
        defer { sqlite3_reset(statement) }
        while true {
            let code = sqlite3_step(statement)
            if code == SQLITE_DONE { return Int(sqlite3_changes(handle)) }
            guard code == SQLITE_ROW else { throw StoreFailure(code) }
        }
    }
    var lastID: Int64 { sqlite3_last_insert_rowid(handle) }

    /// 要么全写进去，要么一行都没有。
    func transaction<T>(_ body: () throws -> T) throws -> T {
        try run("begin immediate")
        do {
            let value = try body()
            try run("commit")
            return value
        } catch {
            sqlite3_exec(handle, "rollback", nil, nil, nil)
            throw error
        }
    }
    /// 里面的几句看到的是同一刻的库：各查各的话，写入的一方可能正好在两句之间提交，前后对不上。
    func snapshot<T>(_ body: () throws -> T) throws -> T {
        try run("begin")
        defer { sqlite3_exec(handle, "rollback", nil, nil, nil) }
        return try body()
    }
    /// 每执行一小段就问一次要不要停；停下时正在跑的那句抛 `.interrupted`。凭每次查询自己的旗子，晚到的取消打断不了下一次查询。
    func interruptible<T>(by flag: StopFlag, _ body: () throws -> T) rethrows -> T {
        sqlite3_progress_handler(handle, 2000, { Unmanaged<StopFlag>.fromOpaque($0!).takeUnretainedValue().isRaised ? 1 : 0 }, Unmanaged.passUnretained(flag).toOpaque())
        defer { sqlite3_progress_handler(handle, 0, nil, nil) }
        return try withExtendedLifetime(flag, body)
    }
}
