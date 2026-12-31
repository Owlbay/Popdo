import Darwin
import Foundation
import SearchCommon
@testable import SearchFiles
import Testing

/// 可单独运行的对照。只用模拟系统返回的候选和内存磁盘，不枚举本机目录。
@MainActor @Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["SEARCH_BENCH_RELEVANCE"] != nil))
struct 搜索相关性基准 {
    /// 每行给出关键词、希望首选的相对路径和其他候选。保留普通精确匹配、同名文件和容易混淆的短词。
    private let cases: [(String, String, [String])] = [
        ("Popdo", "Code/Popdo.xcodeproj", ["Popdo.o", "Popdo.log", "Popdo.tmp", "Popdo.pcm", "Popdo.swiftmodule", "Popdo.swift", "PopdoNotes.txt"]),
        ("计划", "工作/计划.pdf", ["计划.log", "计划.tmp", "计划草稿.md", "年度计划.docx"]),
        ("parser", "Sources/Parser.swift", ["Parser.o", "Parser.swiftdeps", "Parser.swiftmodule", "Parser.swiftdoc", "Parser.pcm", "Parser.tmp", "ParserTests.swift"]),
        ("demo", "示例/demo.mov", ["demo.log", "demo.tmp", "demo.part", "demo.crdownload", "demo.pyc", "demo.class", "demo-1.mov"]),
        ("api", "Docs/API-reference.md", ["apical.txt", "capital.md", "apix.pdf", "mapindex.md"]),
        ("go", "Notes/Go 入门.pdf", ["good.md", "gopher.md", "google.csv", "logo.png"]),
        ("art", "Notes/Modern Art Guide.pdf", ["cart.md", "parts.csv", "smart.png", "party.jpg", "mart.txt", "chart.pdf"]),
        ("kit", "Design/UI Kit 2026.fig", ["skit.md", "skits.csv", "marketkit.png", "newkit.txt"]),
        ("plan", "Team/Q4-plan-final.pdf", ["explain.md", "unplanned.txt", "replan.md", "explants.jpg"]),
        ("build", "Docs/HowToBuild.md", ["rebuild.md", "outbuilding.txt", "prebuild.jpg"]),
        ("readme", "Projects/A/README.md", ["Archive/old/b/c/d/README.md", "README-copy.md"]),
        ("报告", "Documents/报告.pdf", ["Library/Application Support/Sample/报告.pdf", "本周报告.pdf"]),
        ("config", "Code/config.json", ["Library/Caches/config.json", "Code/configuration.txt"]),
        ("报销", "报销.xlsx", ["年度报销.xlsx", "报销清单.pdf", "报销资料.zip"]),
        ("slide", "slide.pdf", ["slides.pdf", "my-slides.pptx", "oldslide.docx"]),
        ("notes", "notes.md", ["notes-archive.txt", "meeting notes.md", "NotesApp.swift"]),
        ("上海", "上海合同.pdf", ["北京上海合同.pdf", "上海市调研报告.docx"]),
        ("invoice", "invoice.pdf", ["invoices-2024.csv", "paid-invoice.txt"]),
        ("notes.log", "logs/notes.log", ["notes.log.1", "notes.log.bak"]),
        ("todo", "Work/todo.md", ["Archive/todo.md", "todo-2024.txt"]),
    ]
    @Test func 前五项() async throws {
        let bench = FilesBench(), session = UUID()
        var first = 0, five = 0, artifacts = 0, displayed = 0
        let extensions: Set<String> = ["o", "log", "tmp", "part", "crdownload", "swiftmodule", "swiftdoc", "swiftdeps", "pcm", "class", "pyc"]
        for (term, target, others) in cases {
            let paths = ([target] + others).map { FilesBench.home + "/" + $0 }
            let hits = paths.enumerated().map { file($1, day: Double($0)) }
            bench.spotlight.set { $0.names = [hits] }
            let rows = try await bench.search(term, session: session, only: .files).items.prefix(5)
            if rows.first?.id == paths[0] { first += 1 }
            if rows.contains(where: { $0.id == paths[0] }) { five += 1 }
            artifacts += rows.count { $0.id != paths[0] && extensions.contains(($0.title as NSString).pathExtension) }
            displayed += rows.count
            print("BENCH query=\(term) top=\(rows.map(\.title))")
        }
        print("BENCH queries=\(cases.count) top1=\(first) top5=\(five) artifacts=\(artifacts) displayed=\(displayed)")
        try await bench.component().searchEnded(session)
    }

    @Test func 同名候选() async throws {
        let bench = FilesBench(), session = UUID()
        let hits = (0..<1000).map { i in file("\(FilesBench.home)/Group-\(i % 7)/report-\(i)." + (i % 5 == 0 ? "log" : "pdf")) }
        bench.spotlight.set { $0.names = [hits] }
        let clock = ContinuousClock()
        var times: [Double] = []
        func cpu() -> Double {
            var usage = rusage()
            getrusage(RUSAGE_SELF, &usage)
            return Double(usage.ru_utime.tv_sec + usage.ru_stime.tv_sec) + Double(usage.ru_utime.tv_usec + usage.ru_stime.tv_usec) / 1e6
        }
        let warm = try await bench.search("report", session: session, only: .files)
        try #require(warm.items.count == 200)
        let start = cpu()
        for _ in 0..<20 {
            let before = clock.now
            let result = try await bench.search("report", session: session, only: .files)
            let t = (clock.now - before).components
            times.append(Double(t.seconds) * 1000 + Double(t.attoseconds) / 1e15)
            #expect(result.isDone && result.items.count == 200)
        }
        let busy = cpu() - start
        try await bench.component().searchEnded(session)
        let idle = cpu()
        try await Task.sleep(for: .seconds(1))
        let rested = cpu() - idle
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        times.sort()
        print("BENCH 1000 p50_ms=\(times[9]) p95_ms=\(times[18]) cpu_ms=\(busy * 50) idle_ms=\(rested * 1000) rss_bytes=\(usage.ru_maxrss)")
    }
}
