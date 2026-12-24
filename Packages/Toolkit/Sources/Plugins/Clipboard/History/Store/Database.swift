import Foundation
import SQLite3

enum StoreError: Error, Equatable {
    /// 库打不开或已损坏。不自动删除，也不另存备份：前者替用户丢数据，后者在他不知道的地方留一份隐私。
    case unreadable
    case full, failed
    /// 已经关库。
    case closed
    /// 提交前代次变了，整个事务作废。
    case superseded
}

/// 系统 SQLite 的薄薄一层。只在 `HistoryStore` 里用，随它串行。
final class Database {
    enum Value { case int(Int64), real(Double), text(String), blob(Data), null }
    private var handle: OpaquePointer?

    init(_ url: URL) throws(StoreError) {
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_NOMUTEX | SQLITE_OPEN_EXRESCODE
        let status = sqlite3_open_v2(url.path, &handle, flags, nil)
        guard status == SQLITE_OK else {
            sqlite3_close_v2(handle)
            handle = nil
            throw status & 0xFF == SQLITE_FULL ? .full : .unreadable
        }
    }
    deinit { sqlite3_close_v2(handle) }

    /// 多条语句，不带参数。
    func execute(_ sql: String) throws(StoreError) {
        let status = sqlite3_exec(handle, sql, nil, nil, nil)
        if status != SQLITE_OK { throw Self.error(status) }
    }
    func run(_ sql: String, _ values: Value...) throws(StoreError) { _ = try rows(sql, values) { _ in () } }
    func query<T>(_ sql: String, _ values: [Value] = [], _ read: (Row) -> T) throws(StoreError) -> [T] { try rows(sql, values, read) }
    var lastID: Int64 { sqlite3_last_insert_rowid(handle) }

    private func rows<T>(_ sql: String, _ values: [Value], _ read: (Row) -> T) throws(StoreError) -> [T] {
        var statement: OpaquePointer?
        let prepared = sqlite3_prepare_v2(handle, sql, -1, &statement, nil)
        guard prepared == SQLITE_OK else { throw Self.error(prepared) }
        defer { sqlite3_finalize(statement) }
        for (index, value) in values.enumerated() {
            let place = Int32(index + 1)
            let status = switch value {
            case .int(let number): sqlite3_bind_int64(statement, place, number)
            case .real(let number): sqlite3_bind_double(statement, place, number)
            // 按长度给而不是到第一个零字节为止：复制来的文字里可以有零字节。空的给不出地址，要另写，否则成了 NULL。
            case .text(let text): text.isEmpty ? sqlite3_bind_text(statement, place, "", 0, Self.copied)
                : Array(text.utf8).withUnsafeBytes { sqlite3_bind_text64(statement, place, $0.bindMemory(to: CChar.self).baseAddress, UInt64($0.count), Self.copied, UInt8(SQLITE_UTF8)) }
            case .blob(let data): data.isEmpty ? sqlite3_bind_zeroblob(statement, place, 0)
                : data.withUnsafeBytes { sqlite3_bind_blob64(statement, place, $0.baseAddress, UInt64($0.count), Self.copied) }
            case .null: sqlite3_bind_null(statement, place)
            }
            guard status == SQLITE_OK else { throw Self.error(status) }
        }
        var result: [T] = []
        while true {
            switch sqlite3_step(statement) {
            case SQLITE_ROW: result.append(read(Row(statement: statement)))
            case SQLITE_DONE: return result
            case let status: throw Self.error(status)
            }
        }
    }
    struct Row {
        fileprivate let statement: OpaquePointer?
        func int(_ column: Int32) -> Int64 { sqlite3_column_int64(statement, column) }
        func optionalInt(_ column: Int32) -> Int? { sqlite3_column_type(statement, column) == SQLITE_NULL ? nil : Int(int(column)) }
        func real(_ column: Int32) -> Double { sqlite3_column_double(statement, column) }
        func text(_ column: Int32) -> String? {
            sqlite3_column_text(statement, column).map { String(decoding: UnsafeBufferPointer(start: $0, count: Int(sqlite3_column_bytes(statement, column))), as: UTF8.self) }
        }
        func data(_ column: Int32) -> Data { sqlite3_column_blob(statement, column).map { Data(bytes: $0, count: Int(sqlite3_column_bytes(statement, column))) } ?? Data() }
    }

    private static let copied = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
    private static func error(_ status: Int32) -> StoreError {
        switch status & 0xFF {
        case SQLITE_FULL: .full
        case SQLITE_CORRUPT, SQLITE_NOTADB, SQLITE_CANTOPEN: .unreadable
        // 磁盘写满时日志文件先报的是读写错误，错误号里才看得出来。
        case SQLITE_IOERR where errno == ENOSPC: .full
        default: .failed
        }
    }
}
