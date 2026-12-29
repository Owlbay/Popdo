import Foundation
import SearchCommon
@testable import SearchIndex
import Testing

@Suite struct 文件名候选 {
    @Test func 旧库分批补齐_中途改名删除和重开不会漏项() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let id = UUID(), reader = IndexReader(folder: folder, disk: World())
        let root = RootView(id: id, title: "work", path: "/work", display: .current, isPaused: false, isLocal: false)
        func find(_ text: String) async throws -> [String] {
            try await reader.find(.parse(text), limit: 10, in: [root], by: StopFlag()).hits.map(\.path)
        }
        do {
            let db = try Database(folder.appending(path: Schema.file))
            for table in Schema.tables { try db.run(table) }
            try db.run("pragma user_version = 1")
            try db.run("insert into root(id,key,volume,relative,entry,inode,mode,pass,count) values(1,?,1,'work',1,1,0,0,1001)", .text(id.uuidString))
            try db.run("insert into entry values(1,1,0,'work','work','','',4,1,1,0,0,0)")
            try db.run("""
                with recursive seq(i) as (values(2) union all select i+1 from seq where i < 1002)
                insert into entry select i,1,1,'item-'||i,'item-'||i,'','',9,0,i,0,0,0 from seq
                """)
        }
        #expect(try await find("item-1002") == ["/work/item-1002"])
        await reader.close()
        do {
            let db = try Schema.open(in: folder)
            #expect(try db.transaction { try NameIndex.backfill(db) })
            #expect(try !NameIndex.ready(db))
            try db.run("update entry set name='new-'||id, fold='new-'||id where id in (2,1002)")
            try db.run("delete from entry where id in (3,1001)")
            #expect(try await find("new-1002") == ["/work/new-1002"])
        }
        let db = try Schema.open(in: folder)
        while try db.transaction({ try NameIndex.backfill(db) }) {}
        #expect(try NameIndex.ready(db))
        #expect(try await find("new-2") == ["/work/new-2"])
        #expect(try await find("new-1002") == ["/work/new-1002"])
        #expect(try await find("item-1001").isEmpty)
        // 同时核对倒排里的旧词已删。只看最终结果，原有的精确过滤会掩盖这一类错误。
        try db.run("insert into name_grams(name_grams, rank) values('integrity-check', 1)")
        await reader.close()
    }

    @MainActor @Test func 特殊符号_同义词_转写_首尾相同仍要核对中间() async throws {
        let bench = IndexBench(), root = "/资料/工作"
        for name in ["截屏-321.png", "绿茶新品.md", "abcXdef", "abcYdef", "👋甲乙.pdf", "a\"b.txt"] {
            bench.world.make(root + "/" + name)
        }
        bench.add(root)
        #expect(await bench.settled())
        #expect(try await bench.paths("截图-321") == [root + "/截屏-321.png"])
        #expect(try await bench.paths("lvcha") == [root + "/绿茶新品.md"])
        #expect(try await bench.paths("lcxp") == [root + "/绿茶新品.md"])
        #expect(try await bench.paths("abcXdef") == [root + "/abcXdef"])
        #expect(try await bench.paths("👋甲乙") == [root + "/👋甲乙.pdf"])
        #expect(try await bench.paths("a\"b") == [root + "/a\"b.txt"])
        await bench.index.shutdown()
    }
}
