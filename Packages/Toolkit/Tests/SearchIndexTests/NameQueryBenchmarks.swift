import Foundation
import SearchCommon
@testable import SearchIndex
import Testing

/// 只量查询，不创建成千上万个文件。用同一份夹具比较不同版本的 IndexReader。
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["SEARCH_BENCH_ROWS"] != nil))
struct 文件名查询基准 {
    /// 事先给出转写，计时不含枚举、分词和读盘核对。每一万条用一个事务。
    private func seed(_ folder: URL, _ root: UUID, _ count: Int) throws {
        let db = try Schema.open(in: folder)
        try db.run("insert into volume(id, key) values(1, 'bench')")
        try db.run("insert into root(id, key, volume, relative, entry, inode, mode, pass, count) values(1, ?, 1, 'bench', 1, 1, 0, 0, ?)", .text(root.uuidString), .int(Int64(count)))
        try db.run("insert into entry values(1, 1, 0, 'bench', 'bench', '', '', 5, 1, 1, 0, 0, 0)")
        for start in stride(from: 0, to: count, by: 10000) {
            try db.run("""
                with recursive seq(i) as (values(?) union all select i+1 from seq where i+1 < ?),
                names as (
                    select i, case i%10
                        when 0 then '合同草稿-' when 1 then '项目周报-' when 2 then '照片整理-'
                        when 3 then 'img_' when 4 then 'report-' when 9 then '截屏-'
                        else 'module_' end || i as stem,
                    case i%10 when 0 then '.pdf' when 1 then '.docx' when 2 then '.jpg'
                        when 3 then '.heic' when 4 then '.xlsx' when 9 then '.png' else '.swift' end as ext,
                    case i%10 when 0 then 'hetongcaogao' when 1 then 'xiangmuzhoubao' when 2 then 'zhaopianzhengli' when 9 then 'jieping' end as py,
                    case i%10 when 0 then 'htcg' when 1 then 'xmzb' when 2 then 'zpzl' when 9 then 'jp' end as ini
                    from seq
                )
                insert into entry(id,tree,parent,name,fold,py,ini,stem,kind,inode,mtime,size,pass)
                select i+2,1,1,stem||ext,stem||ext,coalesce(py||i,''),coalesce(ini||i,''),length(stem),0,i+2,1700000000000000-i,i,0 from names
                """, .int(Int64(start)), .int(Int64(min(start + 10000, count))))
        }
    }

    @Test func 查询() async throws {
        let env = ProcessInfo.processInfo.environment
        let count = try #require(env["SEARCH_BENCH_ROWS"].flatMap(Int.init))
        try #require((10000...1000000).contains(count))
        let rounds = min(50, max(3, Int(env["SEARCH_BENCH_ROUNDS"] ?? "") ?? 10))
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let id = UUID(), clock = ContinuousClock()
        let load = try clock.measure { try seed(folder, id, count) }
        print("BENCH rows=\(count) seed=\(load) bytes=\(Schema.bytes(in: folder))")
        let reader = IndexReader(folder: folder, disk: World())
        let root = RootView(id: id, title: "bench", path: "/bench", display: .current, isPaused: false, isLocal: false)
        let queries = ["module_987", "草稿-123", "zhoubao42", "htcg71", "截图-56", "report 234", "missing-987", "合同", "report", "module", "mo", "od"]
        for text in queries {
            let query = FileQuery.parse(text)
            let warm = try await reader.find(query, limit: 200, in: [root], by: StopFlag())
            var times: [Double] = []
            for _ in 0..<rounds {
                let start = clock.now
                let result = try await reader.find(query, limit: 200, in: [root], by: StopFlag())
                let time = (clock.now - start).components
                times.append(Double(time.seconds) * 1000 + Double(time.attoseconds) / 1e15)
                #expect(result.hits == warm.hits && result.counts == warm.counts)
            }
            times.sort()
            let p50 = times[(rounds - 1) / 2], p95 = times[(rounds * 95 + 99) / 100 - 1]
            let ids = warm.hits.enumerated().reduce(UInt64(0)) { $0 &+ UInt64($1.offset + 1) &* ($1.element.inode ?? 0) }
            print("BENCH query=\(text) hits=\(warm.hits.count) check=\(ids) p50_ms=\(p50) p95_ms=\(p95)")
        }
        await reader.close()
    }
}
