import Contracts
import Darwin
import Foundation
import SearchCommon
@testable import SearchIndex
import Testing
import ToolkitTestSupport

/// 规模测量，平时不跑：`SEARCH_SCALE=10000,100000,1000000` 才开，自己建合成目录、量完删掉。
@MainActor @Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["SEARCH_SCALE"] != nil)) struct 目录索引规模 {
    nonisolated static let sizes = (ProcessInfo.processInfo.environment["SEARCH_SCALE"] ?? "").split(separator: ",").compactMap { Int($0) }

    /// 每个目录一百项，三成是中文名。
    private nonisolated static func build(_ count: Int, at root: String) {
        DispatchQueue.concurrentPerform(iterations: count / 100) { index in
            let folder = "\(root)/分区\(index / 100)/project-\(index)"
            mkdir("\(root)/分区\(index / 100)", 0o755); mkdir(folder, 0o755)
            for item in 0..<99 {
                let number = index * 100 + item
                let name = switch item % 10 { case 0: "合同草稿 \(number).pdf"; case 1: "项目周报-\(number).docx"; case 2: "照片整理\(number).jpg"; case 3: "IMG_\(number).HEIC"; case 4: "report-\(number).xlsx"; case 9: "截屏2026-12-25 \(number).png"; default: "module_\(number).swift" }
                close(open(folder + "/" + name, O_CREAT | O_WRONLY, 0o644))
            }
        }
    }
    private static func usage() -> (memory: Int, peak: Int, processor: Double) {
        var info = task_vm_info_data_t(), count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size), times = rusage()
        _ = withUnsafeMutablePointer(to: &info) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) } }
        getrusage(RUSAGE_SELF, &times)
        return (Int(info.phys_footprint) >> 20, Int(info.ledger_phys_footprint_peak) >> 20, Double(times.ru_utime.tv_sec + times.ru_stime.tv_sec) + Double(times.ru_utime.tv_usec + times.ru_stime.tv_usec) / 1e6)
    }

    @Test(arguments: sizes) func 量(count: Int) async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "SearchScale-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let (volume, relative) = try #require(SystemVolumes().locate(folder.path)), root = volume.path(of: relative)
        await Task.detached { Self.build(count, at: root) }.value

        let bench = IndexBench(), index = DirectoryIndex(context: bench.bench.capabilities.context(for: bench.owner, manifest: Holder.manifest)), clock = ContinuousClock()
        bench.settings.roots = [RootRecord(title: "规模", path: root, volume: volume.key, relative: relative)]
        let before = Self.usage(), started = clock.now
        index.apply(bench.settings)
        while !(index.isIdle && index.roots[0].display == .current) { try await Task.sleep(for: .milliseconds(20)) }
        let scan = clock.now - started, after = Self.usage()
        let total = index.roots[0].count
        #expect(total == count + count / 10_000)

        var times: [Duration] = []
        let words = ["合同", "htcg", "zhoubao", "report", "module_12", "img", "照片整理99", "a", "找不到的", "project-7", "种类:图片", "种类:音频", "改于:今天 合同", "大小:>100mb", "\"周报-1\" *.docx", "截图", "报告 -截图"]
        for _ in 0..<10 {
            for word in words {
                let from = clock.now
                _ = try await index.query(.parse(word), limit: 200)
                times.append(clock.now - from)
            }
        }
        times.sort()
        var shots: [Duration] = []
        for _ in 0..<40 { let from = clock.now; #expect(try await !index.query(.parse("截图"), limit: 200).hits.isEmpty); shots.append(clock.now - from) }
        shots.sort()
        // 只写条件的最重：对得上的最多，「改于:今天」就是全部。
        var filters: [Duration] = []
        for round in 0..<60 { let from = clock.now; #expect(try await !index.query(.parse(["种类:图片", "改于:今天", "改于:今天 种类:代码"][round % 3]), limit: 200).hits.isEmpty); filters.append(clock.now - from) }
        filters.sort()
        var seen: [Duration] = []
        for round in 0..<10 {
            let old = root + "/分区0/project-\(round)/module_\(round * 100 + 5).swift", new = "改名\(round)号.swift"
            let from = clock.now
            #expect(rename(old, root + "/分区0/project-\(round)/" + new) == 0)
            while try await index.query(.parse(new), limit: 5).hits.isEmpty, clock.now - from < .seconds(20) { try await Task.sleep(for: .milliseconds(10)) }
            seen.append(clock.now - from)
        }
        seen.sort()
        while !index.isIdle { try await Task.sleep(for: .milliseconds(20)) }
        // 重启后没有改动时要多久、列多少。
        index.searchEnded()
        try await Task.sleep(for: .seconds(1))
        let idle = Self.usage()
        try await Task.sleep(for: .seconds(2))
        let still = Self.usage(), bytes = Schema.bytes(in: bench.folder)
        let clearing = clock.now
        bench.settings.roots = []; index.apply(bench.settings)
        while !index.isIdle || !index.roots.isEmpty { try await Task.sleep(for: .milliseconds(20)) }
        let removal = clock.now - clearing
        await index.shutdown()
        print("规模 \(total) 项｜首扫 \(scan)，处理器 \(String(format: "%.1f", after.processor - before.processor)) 秒｜库 \(bytes >> 20) MB｜查询 P50 \(times[times.count / 2]) P95 \(times[times.count * 95 / 100]) 最慢 \(times.last!)｜「截图」 P50 \(shots[20]) P95 \(shots[38])｜只写条件 P50 \(filters[30]) P95 \(filters[57])｜改名可见 中位 \(seen[5]) 最慢 \(seen.last!)｜内存 扫前 \(before.memory) 扫后空闲 \(idle.memory) 峰值 \(after.peak) MB｜空闲两秒处理器 \(String(format: "%.3f", still.processor - idle.processor)) 秒｜移除 \(removal)")
        #expect(seen.last! < .seconds(2))
        if count <= 100_000 { #expect(times[times.count * 95 / 100] <= .milliseconds(100)); #expect(shots[38] <= .milliseconds(100)); #expect(filters[57] <= .milliseconds(100)) }
    }
}

/// 拿真的代码仓库量一量，平时不跑：`SEARCH_REPO=<仓库>` 才开，只读它，库建在自己的临时目录里。
@MainActor @Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["SEARCH_REPO"] != nil)) struct 目录索引真仓库 {
    @Test func 扫描本仓库_开发缓存一行不收() async throws {
        let (volume, relative) = try #require(SystemVolumes().locate(ProcessInfo.processInfo.environment["SEARCH_REPO"] ?? "")), root = volume.path(of: relative)
        var results: [(count: Int, bytes: Int)] = []
        for off in [Set(CacheRule.Group.allCases), []] {
            let bench = IndexBench(), index = DirectoryIndex(context: bench.bench.capabilities.context(for: bench.owner, manifest: Holder.manifest)), clock = ContinuousClock()
            bench.settings.offCacheGroups = off
            bench.settings.roots = [RootRecord(title: "仓库", path: root, volume: volume.key, relative: relative)]
            let started = clock.now
            index.apply(bench.settings)
            while !(index.isIdle && index.roots.first?.display == .current) { try await Task.sleep(for: .milliseconds(20)); try #require(clock.now - started < .seconds(300)) }
            let scan = clock.now - started, skipped = index.skipped, count = index.roots[0].count
            await index.shutdown()   // 收尾时把日志并回库里，大小才准
            let bytes = Int(Schema.bytes(in: bench.folder))
            results.append((count, bytes))
            print("仓库 \(off.isEmpty ? "略过开发缓存" : "关掉全部规则组")：\(count) 项｜库 \(bytes >> 10) KB｜扫描 \(scan)｜略过 \(skipped.map { "\($0.key.title) \($0.value)" }.sorted().joined(separator: "、"))")
            guard off.isEmpty else { continue }
            #expect(!skipped.isEmpty)
            let database = try #require(try IndexReader.open(in: bench.folder))
            let rows = try database.all("""
                with recursive below(id, path, kind) as (select id, '', kind from entry where tree > 0 and parent = 0
                  union all select e.id, b.path || '/' || e.name, e.kind from entry e join below b on e.parent = b.id where e.tree > 0)
                select path, kind from below where path <> ''
                """) { (path: $0.text(0), kind: $0.int(1)) }
            #expect(rows.count >= count)
            let bad = rows.filter { row in ["DerivedData", "node_modules", "ModuleCache.noindex"].contains { row.path.dropLast((row.path as NSString).lastPathComponent.count).contains("/\($0)/") } }
            #expect(bad.isEmpty, "\(bad.prefix(5))")
            let folders = Set(rows.filter { access(root + $0.path + "/ModuleCache.noindex", F_OK) == 0 }.map(\.path))
            let within = rows.filter { row in folders.contains { row.path.hasPrefix($0 + "/") } }
            #expect(within.isEmpty, "\(within.prefix(5))")
        }
        #expect(results[1].count < results[0].count && results[1].bytes < results[0].bytes)
    }
}
