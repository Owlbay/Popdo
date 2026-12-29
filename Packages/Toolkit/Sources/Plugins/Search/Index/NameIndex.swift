import Foundation
import SearchCommon

/// 只保存连续三个字符到编号的映射。命中只代表候选，完整匹配和排序仍由 Scan 负责。
enum NameIndex {
    private static let cursor = "select cast(value as integer) from meta where key = 'nameThrough'"
    private static let present = "select 1 from sqlite_master where type = 'table' and name = 'name_grams'"

    static func ready(_ db: Database) throws -> Bool {
        try db.first(present + " and not exists (\(cursor))") { $0.int(0) } != nil
    }

    /// 旧库打开时不重写 entry。后台还没补齐前照原来的路径查询。
    static func install(_ db: Database) throws {
        guard try db.first(present, read: { $0.int(0) }) == nil else { return }
        try db.transaction {
            try db.run("""
                create virtual table name_grams using fts5(fold, py, ini, content='entry', content_rowid='id',
                    tokenize='trigram case_sensitive 1', detail=none, columnsize=0)
                """)
            try db.run("insert into meta select 'nameThrough', '0' where exists (select 1 from entry)")
            // 回填期间，游标以后的行等轮到它时再读。游标以前的行（包括复用的编号）随 entry 同步。
            let last = "coalesce((\(cursor)), 9223372036854775807)"
            let add = "insert into name_grams(rowid,fold,py,ini) values(new.id,new.fold,new.py,new.ini);"
            let remove = "insert into name_grams(name_grams,rowid,fold,py,ini) values('delete',old.id,old.fold,old.py,old.ini);"
            try db.run("create trigger grams_add after insert on entry when new.id <= \(last) begin \(add) end")
            try db.run("create trigger grams_remove after delete on entry when old.id <= \(last) begin \(remove) end")
            try db.run("create trigger grams_change after update of fold,py,ini on entry when (old.fold <> new.fold or old.py <> new.py or old.ini <> new.ini) and old.id <= \(last) begin \(remove) \(add) end")
        }
    }

    static func needsBackfill(_ db: Database) throws -> Bool {
        try db.first(cursor) { $0.int(0) } != nil
    }

    /// 由既有的后台调度器分批调用。进度与倒排记录写在同一事务里，中断后从上次提交处继续。
    static func backfill(_ db: Database) throws -> Bool {
        guard let after = try db.first(cursor, read: { $0.int(0) }) else { return false }
        let end = try db.first("select max(id) from (select id from entry where id > ? order by id limit 1000)", .int(after)) { $0.int(0) } ?? 0
        if end > after {
            try db.run("insert into name_grams(rowid,fold,py,ini) select id,fold,py,ini from entry where id > ? and id <= ?", .int(after), .int(end))
            try db.run("update meta set value = ? where key = 'nameThrough'", .int(end))
            return true
        }
        try db.run("delete from meta where key = 'nameThrough'")
        return false
    }

    /// 取首尾两段，限制长词的查询开销。每段恰好三个 Unicode 标量，符号一律按字面处理。
    static func pattern(_ query: FileQuery) -> String? {
        guard query.place == nil || query.literals.isEmpty else { return nil }
        var clauses: [String] = []
        for written in query.words {
            let word = query.needle(written)
            guard word.unicodeScalars.count >= 3, !word.contains("/"), !word.utf8.contains(0) else { continue }
            let variants = query.phrases.contains(written) ? [word] : FileQuery.spellings(word) + [Names.spelling(word)]
            let alternatives = Set(variants).sorted().map { text in
                let scalars = text.unicodeScalars
                let grams = Set([String(scalars.prefix(3)), String(scalars.suffix(3))])
                return grams.sorted().map { "\"" + $0.replacingOccurrences(of: "\"", with: "\"\"") + "\"" }.joined(separator: " AND ")
            }
            clauses.append("(" + alternatives.joined(separator: " OR ") + ")")
            if clauses.count == 3 { break }
        }
        return clauses.isEmpty ? nil : clauses.joined(separator: " AND ")
    }
}
