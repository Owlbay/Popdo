import Foundation
@testable import StageCheck
import Testing

@Suite struct 阶段报告 {
    private let baseline = Environment(chip: "Apple M1", memoryGiB: 8, system: "15.6", power: "接电", display: "主屏 2560×1600，60 Hz")
    private let capture: Set<String> = ["CaptureShot", "CaptureEditor", "CapturePin"]
    private func make(_ delivered: Set<String>, source: Source = .device, commit: String = "abc", on environment: Environment? = nil) throws -> StageReport {
        StageReport(stage: "P0", version: "0.1.0", commit: commit, date: Date(timeIntervalSince1970: 1_800_000_000), environment: environment ?? baseline, source: source, notes: ["屏幕录制：未授权"], inventory: try inventory(), delivered: delivered)
    }
    /// 三轮合成样本，都在预算内。
    private func samples(memory: Double = 60) -> [Metric: [Round]] {
        func three(_ round: Round) -> [Round] { Array(repeating: round, count: 3) }
        return [.firstOpen: three(Round([420])), .memory: three(Round(Array(repeating: memory * 1_048_576, count: 600), seconds: 600, warmup: 120)), .cpu: three(Round([1.2], seconds: 600, warmup: 120)),
                .wakeups: three(Round([900], seconds: 600, warmup: 120)), .wake: three(Round(Array(repeating: 60, count: 100)))]
    }

    @Test func 没跑的都写未测_没交付的写原因_步数在表里() throws {
        let report = try make(capture), text = report.markdown()
        for row in report.rows { for metric in Metric.allCases { guard case .untested(let why) = report.verdict(row, metric) else { Issue.record("\(row.id)"); continue }; #expect(!why.isEmpty) } }
        #expect(report.bundleVerdict == .untested("没有构建"))
        #expect(text.contains("| 只开 搜索 · 应用 | 未测：未交付（P0） |") && text.contains("| 只开 截图 · 贴图 | 未测：这次没有跑 |") && text.contains("| 压力测试 | 未测：未交付") && text.contains("| 空宿主 | 未测：这次没有跑 |"))
        #expect(text.contains("| 区域截图到可粘贴 | 按截图键 → 框选 → 回车 | 3 | 3 | 三步复制") && text.contains("| 停止录制 | 点菜单栏图标 → 点停止那一行 | 2 | 2 | 未测：未交付 |"))
        #expect(text.contains("| 已有图片到编辑 | 拖进搜索面板 → 回车 | 2 | 2 | 未测：没有对应的测试 |") && text.contains("屏幕录制：未授权") && !text.contains("达标"))
    }
    @Test func 推荐配置给结论_其他组合单独报告_各列都在() throws {
        var report = try make(capture)
        report.record(samples(), for: "recommended"); report.record(samples(), for: "off")
        report.bundle = BundleSize(total: 10 * 1_048_576, icons: 1_464_760, emptyHost: 6 * 1_048_576, modules: ["CaptureShot": 200_000])
        let rows = Dictionary(uniqueKeysWithValues: report.rows.map { ($0.id, $0) }), text = report.markdown()
        #expect(report.verdict(rows["recommended"]!, .wake) == .pass && report.verdict(rows["recommended"]!, .firstOpen) == .recorded("没有预算"))
        #expect(report.verdict(rows["off"]!, .memory) == .recorded("预算只对推荐配置") && report.bundleVerdict == .pass)
        for title in ["首次打开", "内存中位数", "CPU 累计", "唤醒次数", "面板唤起 P95", "图标资源", "空宿主构建", "插件带来 +4096.0 KiB"] { #expect(text.contains(title), "\(title)") }
        report.bundle?.total = 36 * 1_048_576
        #expect(report.bundleVerdict == .fail("超出 35.00 MiB"))
    }
    @Test func 再跑只往后加_作废的带着原因留下() throws {
        var report = try make(capture)
        let slow = Round(Array(repeating: 300, count: 100)), fast = Round(Array(repeating: 60, count: 100))
        report.record([.wake: [slow]], for: "recommended"); report.record([.wake: [fast]], for: "recommended")
        #expect(report.rows[0].cells[.wake]?.rounds == [slow, fast] && report.rounds(of: "recommended") == 2 && report.rounds(of: "off") == 0)
        report.observe([Observation(name: "活动归属", value: "无", phase: .before, round: 1)], for: "recommended")
        report.void("recommended", because: "忘了退出同类软件", date: Date(timeIntervalSince1970: 1_800_000_000))
        #expect(report.rounds(of: "recommended") == 0 && report.verdict(report.rows[0], .wake) == .untested("作废后还没有重测") && report.verdict(report.rows[0], .cpu) == .untested("这次没有跑"))
        report.record(samples(), for: "recommended")
        report.fail("off", because: "第 2 轮中断：应用退出了")
        let text = report.markdown()
        #expect(report.rows[0].voided[0].cells[.wake]?.rounds == [slow, fast] && report.verdict(report.rows[0], .wake) == .pass)
        #expect(text.contains("| 推荐配置（有作废的样本，见下） |") && text.contains("忘了退出同类软件。面板唤起 P95 300.0 毫秒 / 60.0 毫秒；活动归属，第 1 轮：无") && text.contains("第 2 轮中断：应用退出了"))
    }
    @Test func 接着写同一版本的_别的版本有样本就拒绝() throws {
        var old = try make(capture, commit: "a-dirty.01")
        old.bundle = BundleSize(total: 5, icons: 1)
        var clean = try make(capture, commit: "b")
        try clean.resume(old)                                             // 旧的没有样本，从头写
        #expect(clean.bundle == nil)
        old.record(samples(), for: "recommended"); old.record([.cpu: [Round([1])]], for: "off", .after); old.fail("off", because: "中断")
        old.observe([Observation(name: "峰值", value: "1", phase: .after, round: 1)], for: "off")
        var same = try make(capture, commit: "a-dirty.01")
        try same.resume(old)
        #expect(same.rows[0].cells == old.rows[0].cells && same.rows[1].after == old.rows[1].after && same.rows[1].voided.count == 1 && same.rows[1].observations == old.rows[1].observations && same.bundle == old.bundle && same.notes == old.notes)
        for other in [try make(capture, commit: "a-dirty.02"), try make(capture, source: .standIn, commit: "a-dirty.01"), try make(capture, commit: "a-dirty.01", on: Environment(chip: "Apple M1", memoryGiB: 8, system: "15.7"))] {
            var other = other
            #expect(throws: StageError.self) { try other.resume(old) }
        }
        var failed = try make(capture, commit: "a")
        failed.fail("off", because: "中断")
        #expect(throws: StageError.self) { try clean.resume(failed) }      // 只有失败记录也不能悄悄盖掉
    }
    @Test func 没提交的改动不同_就是不同的版本() {
        let one = StageReport.revision("abc", changes: Data("一".utf8)), two = StageReport.revision("abc", changes: Data("二".utf8))
        #expect(StageReport.revision("abc", changes: Data()) == "abc" && one.hasPrefix("abc-dirty.") && one != two && one == StageReport.revision("abc", changes: Data("一".utf8)))
    }
    @Test func 任务前后分开记_列出差值_没填的归属与残留写未测() throws {
        func round(_ mib: Double) -> Round { Round(Array(repeating: mib * 1_048_576, count: 600), seconds: 600, warmup: 120) }
        var report = try make(capture.union(["CaptureScroll"]))
        report.record([.memory: [round(60)]], for: "load.scroll")
        for size in [62.0, 63, 64, 65, 66] { report.record([.memory: [round(size)]], for: "load.scroll", .after) }
        report.observe([Observation(name: "残留任务", value: "0", phase: .after, round: 5), Observation(name: "峰值", value: "312 MiB", phase: .after, round: 1)], for: "load.scroll")
        report.record(samples(), for: "recommended")
        let text = report.markdown()
        #expect(report.rounds(of: "load.scroll") == 1 && report.rounds(of: "load.scroll", .after) == 5)
        #expect(text.contains("| 推荐加长截图 | 内存中位数 | 60.0 MiB | 62.0 MiB / 63.0 MiB / 64.0 MiB / 65.0 MiB / 66.0 MiB | +4.0 MiB | 只记数值：预算只对推荐配置 |"))
        #expect(text.contains("| 未测 | 任务后第 5 轮：0 | 未测 |") && text.contains("- 推荐加长截图，峰值，任务后第 1 轮：312 MiB"))
        #expect(text.split(separator: "\n").first { $0.hasPrefix("| 推荐配置 |") }?.hasSuffix("| 未测 | 未测 | 未测 |") == true)
        #expect(try Observation.parse("峰值 = 3=4") == ("峰值", "3=4") && (try? Observation.parse("峰值")) == nil)
    }
    @Test func 替身与别的设备写不出达标() throws {
        for (source, environment) in [(Source.standIn, baseline), (.device, Environment(chip: "Apple M5 Max", memoryGiB: 128, system: "27.3"))] {
            var report = try make(capture, source: source, on: environment)
            report.record(samples(), for: "recommended")
            report.bundle = BundleSize(total: 1, icons: 0)
            #expect(!report.markdown().contains("达标"))
        }
        #expect(try make(capture, source: .standIn).markdown().contains("样本来自替身"))
    }
    @Test func 增量逐项列来源_推荐配置少开了会写出来() throws {
        var old = try make(capture, commit: "old"), new = try make(capture.union(["OCRVision"]), commit: "new")
        old.record(samples(), for: "recommended"); new.record(samples(memory: 70), for: "recommended")
        old.bundle = BundleSize(total: 1_000_000, icons: 1000, modules: ["CaptureShot": 5000, "Look": 300])
        new.bundle = BundleSize(total: 1_051_200, icons: 1000, modules: ["CaptureShot": 4000, "Look": 300, "OCRVision": 51_200])
        let changes = new.changes(since: old)
        #expect(changes.prefix(4) == ["安装体积 +50.0 KiB，其中图标 +0.0 KiB", "　OCRVision +50.0 KiB（新增）", "　CaptureShot −1.0 KiB", "推荐配置的开启项 新增 ocr.text"])
        #expect(changes[4] == "推荐配置：首次打开 +0.0 毫秒，内存中位数 +10.0 MiB，CPU 累计 +0.00 单核秒，唤醒次数 +0 次，面板唤起 P95 +0.0 毫秒")
        #expect(old.changes(since: new).contains("推荐配置的开启项 减少 ocr.text") && new.markdown(since: old).contains("## 与 P0（old）相比"))
    }
    @Test func 设备或来源不同时不比较数字() throws {
        var old = try make(capture, on: Environment(chip: "Apple M5 Max", memoryGiB: 128, system: "27.3")), new = try make(capture)
        old.record(samples(), for: "recommended"); new.record(samples(), for: "recommended")
        #expect(new.changes(since: old) == ["推荐配置：设备或样本来源不同，不比较"])
    }
    @Test func 存下再读回_原始样本一个不少_超时的也在() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "ReleaseMatrix-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        var report = try make(capture)
        let round = Round((0..<100).map { $0 == 3 ? nil : 50 })
        report.record([.wake: [round, round, round]], for: "recommended")
        report.record([.memory: [Round([1], seconds: 600, warmup: 0)]], for: "off", .after); report.void("off", because: "换了电源")
        try report.write(to: folder)
        let back = try StageReport(contentsOf: folder.appending(path: "P0.json"))
        #expect(back.rows[0].cells[.wake]?.rounds == [round, round, round] && back.rows[1].voided[0].after[.memory]?.rounds[0].warmup == 0 && back.environment == baseline && back.steps.count == report.steps.count)
        #expect(try String(contentsOf: folder.appending(path: "P0.md"), encoding: .utf8) == back.markdown())
    }
}

@Suite struct 体积 {
    @Test func 应用包按文件逻辑字节相加_图标单列_链接不算() throws {
        let app = FileManager.default.temporaryDirectory.appending(path: "ReleaseMatrix-\(UUID().uuidString)/假.app"), resources = app.appending(path: "Contents/Resources")
        defer { try? FileManager.default.removeItem(at: app.deletingLastPathComponent()) }
        try FileManager.default.createDirectory(at: resources, withIntermediateDirectories: true)
        try Data(count: 100).write(to: app.appending(path: "Contents/main"))
        try Data(count: 30).write(to: resources.appending(path: "AppIcon.icns")); try Data(count: 20).write(to: resources.appending(path: "Assets.car"))
        try FileManager.default.createSymbolicLink(at: resources.appending(path: "link"), withDestinationURL: app.appending(path: "Contents/main"))
        #expect(try BundleSize.measure(app) == BundleSize(total: 150, icons: 50))
        #expect(throws: StageError.self) { try BundleSize.measure(resources.appending(path: "没有")) }
    }
    @Test func 链接映射按模块归并_只在内存里的与被剔除的不算() {
        let map = """
        # Object files:
        [  0] linker synthesized
        [  1] /b/MacToolkit.build/Objects-normal/arm64/Pin+Registration.o
        [  2] /b/MacToolkit.build/Objects-normal/arm64/main.o
        [  3] /b/Products/Release/CapturePin.o
        [  4] /SDK/usr/lib/libobjc.tbd
        # Sections:
        # Address\tSize    \tSegment\tSection
        0x1000\t0x100\t__TEXT\t__text
        0x2000\t0x100\t__DATA\t__bss
        # Symbols:
        # Address\tSize    \tFile  Name
        0x1000\t0x00000010\t[  1] _a
        0x1010\t0x00000020\t[  2] _main
        0x1030\t0x00000040\t[  3] literal string: a\tb
        0x1070\t0x00000008\t[  0] _stub
        0x2000\t0x00000080\t[  3] _zero
        # Dead Stripped Symbols:
        # \tSize    \tFile  Name
        <<dead>>\t0x00000100\t[  3] _gone
        """
        #expect(BundleSize.modules(linkMap: map) == ["应用外壳": 0x30, "CapturePin": 0x40, "系统与链接器": 8])
    }
}
