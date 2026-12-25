import Foundation
import SQLite3
import Synchronization

enum StoreError: Error, Equatable {
    /// 库打不开或已损坏。不自动删除，也不另存备份：前者替用户丢数据，后者在他不知道的地方留一份隐私。
    case unreadable
    case full, failed
    /// 已经关库。
    case closed
    /// 提交前代次变了，整个事务作废。
    case superseded
    /// 查到一半或整理到一半被叫停，什么也没改。
    case interrupted
}

/// 叫一次查询或一次整理停下。每次一个，不复用：叫晚了也只碰得到自己那一次，伤不到后面的写入。
final class Halt: Sendable {
    private let flag = Mutex(false)
    var isSet: Bool { flag.withLock { $0 } }
    func set() { flag.withLock { $0 = true } }
}

/// 系统 SQLite 的薄薄一层。只在 `HistoryStore` 里用，随它串行。
final class Database {
    enum Value { case int(Int64), real(Double), text(String), blob(Data), null }
    private var handle: OpaquePointer?
    /// 只给测试用：每执行一句叫一次。
    var log: (@Sendable (String) -> Void)?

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
        log?(sql)
        let status = sqlite3_exec(handle, sql, nil, nil, nil)
        if status != SQLITE_OK { throw Self.error(status) }
    }
    func run(_ sql: String, _ values: Value...) throws(StoreError) { _ = try query(sql, values) { _ in () } }
    /// - Parameter isStopped: 执行期间不时问一次，说停就停，抛 `.interrupted`。只管这一句，别的语句不受影响。
    func query<T>(_ sql: String, _ values: [Value] = [], until isStopped: (() -> Bool)? = nil, _ read: (Row) -> T) throws(StoreError) -> [T] {
        guard let isStopped else { return try rows(sql, values, read) }
        if isStopped() { throw .interrupted }
        let check = Check(isStopped)
        // 每 1000 步问一次：搜索时约一百行。
        sqlite3_progress_handler(handle, 1000, { Unmanaged<Check>.fromOpaque($0!).takeUnretainedValue().isStopped() ? 1 : 0 }, Unmanaged.passUnretained(check).toOpaque())
        defer { sqlite3_progress_handler(handle, 0, nil, nil); withExtendedLifetime(check) {} }
        return try rows(sql, values, read)
    }
    private final class Check {
        let isStopped: () -> Bool
        init(_ isStopped: @escaping () -> Bool) { self.isStopped = isStopped }
    }
    /// 顺着读库文件的一块，读到的不要，只为让它进系统缓存。借 SQLite 已经打开的那个文件：另开一个再关上，会放掉它加在文件上的锁。
    /// - Returns: 后面还有没有；读不成也是没有。
    func skim(from place: Int64, _ count: Int) -> Bool {
        var file: UnsafeMutablePointer<sqlite3_file>?
        guard sqlite3_file_control(handle, "main", SQLITE_FCNTL_FILE_POINTER, &file) == SQLITE_OK, let file, let read = file.pointee.pMethods?.pointee.xRead else { return false }
        let buffer = UnsafeMutableRawPointer.allocate(byteCount: count, alignment: 16)
        defer { buffer.deallocate() }
        return read(file, buffer, Int32(count), place) == SQLITE_OK      // 读到头的那一块不满，报的是读短了
    }
    var lastID: Int64 { sqlite3_last_insert_rowid(handle) }

    private func rows<T>(_ sql: String, _ values: [Value], _ read: (Row) -> T) throws(StoreError) -> [T] {
        log?(sql)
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
        case SQLITE_INTERRUPT: .interrupted
        case SQLITE_CORRUPT, SQLITE_NOTADB, SQLITE_CANTOPEN: .unreadable
        // 磁盘写满时日志文件先报的是读写错误，错误号里才看得出来。
        case SQLITE_IOERR where errno == ENOSPC: .full
        default: .failed
        }
    }
}
