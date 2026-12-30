import Foundation
import SearchCommon
@testable import SearchFiles
import Testing

/// 只量系统交回候选以后 Popdo 的筛选开销。不给 FileDisk，不访问用户文件。
@Test(.enabled(if: ProcessInfo.processInfo.environment["SEARCH_BENCH_ROWS"] != nil))
func 系统搜索候选基准() throws {
    let files = (0..<1000).map { SpotlightFile(path: "/bench/项目周报-\($0).pdf") }
    let places = FilePlaces(FilesSettings(), nil)
    for term in ["项目周报", "xmzb"] {
        let query = FileQuery.parse(term)
        var times: [Double] = []
        for round in 0...20 {
            var filter = FileFilter(query: query, places: places, excludes: ExcludeFilter([]), disk: nil, place: nil, inContents: false)
            let start = ContinuousClock.now
            let hits = files.compactMap { filter.hit($0) }
            let time = (ContinuousClock.now - start).components
            #expect(hits.count == files.count && hits.allSatisfy { $0.level == (term == "xmzb" ? 2 : 1) })
            if round > 0 { times.append(Double(time.seconds) * 1000 + Double(time.attoseconds) / 1e15) }
        }
        times.sort()
        print("BENCH spotlight=\(term) hits=1000 p50_ms=\(times[9]) p95_ms=\(times[18])")
    }
}
