import Foundation
import StageCheck

/// 用法见 `Verification/StageReports/README.md`。
@main struct StageCheckTool {
    static let usage = """
    stagecheck list                                   列出组合，标明哪些还不能测
    stagecheck build  --stage P0                      构建完整应用与空宿主，记体积，其余写未测
    stagecheck run    --stage P0 [--combos a,b]       构建，再逐个组合启动应用跑三轮（会按键，只在没人用电脑时跑）
    stagecheck sample --stage P0 --combo 编号 --phase before|after --pid 进程 --log 名称=内容
                                                      给照步骤操作的组合补一轮空闲采样，并记下看到的；不写 --pid 就只记，--round 指明第几轮
    stagecheck cut    --combo 编号 | --without 目标,… --into 目录   在一份拷贝里去掉别的功能，单独构建
    stagecheck inputs --combo 编号 --into 目录         生成这个组合的合成输入
    共用：--out 报告目录  --work 构建目录  --against 上一份.json  --note 说明,…  --root 仓库目录
    run：--rounds 3 --warmup 120 --seconds 600 --presses 100，--app 现成的应用，--host 现成的空宿主，--source standIn 表示它们是替身
         已有的轮次不重跑，只补到够数；确实要重测用 --redo 原因，旧的几轮作为作废样本留在报告里
    """
    static let names: Set<String> = ["stage", "combos", "combo", "pid", "without", "into", "out", "work", "against", "note", "root",
                                     "rounds", "warmup", "seconds", "presses", "app", "host", "source", "redo", "phase", "log", "round"]

    static func main() async {
        do {
            guard let command = CommandLine.arguments.dropFirst().first else { print(usage); return }
            let job = try Job(Options(CommandLine.arguments.dropFirst(2), allowed: names))
            switch command {
            case "list": job.list()
            case "build": try job.build()
            case "run": try job.run()
            case "sample": try job.sample()
            case "cut": try job.cut()
            case "inputs": try await job.inputs()
            default: print(usage); exit(64)
            }
        } catch { say("没有完成：\(error)"); exit(1) }
    }
}

struct Job {
    let options: Options, root: URL, inventory: Inventory, delivered: Set<String>, combos: [Combo], out: URL, work: URL

    init(_ options: Options) throws {
        self.options = options
        root = options.url("root") ?? (0..<5).reduce(URL(filePath: #filePath)) { url, _ in url.deletingLastPathComponent() }
        inventory = try Inventory(contentsOf: root.appending(path: "Verification/StageReports/combos.json"))
        delivered = try Delivery.modules(in: root)
        combos = Matrix.combos(inventory, delivered: delivered)
        out = options.url("out") ?? root.appending(path: "Verification/StageReports")
        work = options.url("work") ?? root.appending(path: "build/stage")
    }
    func list() { for combo in combos { print([combo.id, combo.title, combo.blocked ?? combo.enabled.joined(separator: " ")].joined(separator: "\t")) } }

    // MARK: 报告

    /// 提交号，加上会影响结果的未提交改动的指纹。报告自己也在仓库里，不能算进去。
    private func revision() throws -> String {
        let paths = ["App", "Config", "MacToolkit.xcodeproj", "Packages/Toolkit", "Verification/StageReports/combos.json"]
        var changes = try Data(shell("/usr/bin/git", ["diff", "HEAD", "--binary", "--no-ext-diff", "--"] + paths, in: root).utf8)
        for path in try shell("/usr/bin/git", ["-c", "core.quotepath=off", "ls-files", "--others", "--exclude-standard", "--"] + paths, in: root).split(separator: "\n") {
            changes += Data(path.utf8) + (try Data(contentsOf: root.appending(path: path)))
        }
        return StageReport.revision(try shell("/usr/bin/git", ["rev-parse", "--short", "HEAD"], in: root), changes: changes)
    }
    /// 接着写已有的那份，合并规则见 `StageReport.resume`。
    private func report() throws -> StageReport {
        guard let stage = options["stage"] else { throw StageError("要写明 --stage") }
        guard let source = options["source"].map({ Source(rawValue: $0) }) ?? .device else { throw StageError("--source 只能是 device 或 standIn") }
        let version = try String(contentsOf: root.appending(path: "Config/Base.xcconfig"), encoding: .utf8).firstMatch(of: /MARKETING_VERSION = (\S+)/).map { String($0.1) } ?? ""
        var report = StageReport(stage: stage, version: version, commit: try revision(),
                                 environment: .current(), source: source, notes: options.list("note") ?? [], inventory: inventory, delivered: delivered)
        let file = out.appending(path: "\(stage).json")
        guard FileManager.default.fileExists(atPath: file.path) else { return report }
        do { try report.resume(StageReport(contentsOf: file)) } catch { throw StageError("\(file.path)：\(error)。换一个 --out，或先把它移走") }
        return report
    }
    private func save(_ report: StageReport) throws {
        try report.write(to: out, since: options.url("against").map(StageReport.init(contentsOf:)))
        say("已写入 \(out.appending(path: "\(report.stage).md").path)")
    }

    // MARK: 构建

    /// 用构建设置里的 Release，并带出链接映射。`folder` 之外不写任何东西。
    @discardableResult private func release(of source: URL, into folder: URL, xcconfig: String? = nil) throws -> URL {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try shell("/usr/bin/xcodebuild", ["-project", "MacToolkit.xcodeproj", "-scheme", "MacToolkit", "-configuration", "Release", "-destination", "platform=macOS,arch=arm64",
                                          "-derivedDataPath", folder.path] + (xcconfig.map { ["-xcconfig", $0] } ?? []) + ["-jobs", "6", "ARCHS=arm64", "LD_GENERATE_MAP_FILE=YES", "build"],
                  in: source, log: folder.appending(path: "build.log"))
        return folder.appending(path: "Build/Products/Release/MacToolkit.app")
    }
    private func size(of app: URL, in folder: URL) throws -> BundleSize {
        var size = try BundleSize.measure(app)
        let map = folder.appending(path: "Build/Intermediates.noindex/MacToolkit.build/Release/MacToolkit.build/MacToolkit-LinkMap-normal-arm64.txt")
        size.modules = try BundleSize.modules(linkMap: String(decoding: Data(contentsOf: map), as: UTF8.self))
        return size
    }
    @discardableResult func build() throws -> (app: URL, host: URL) {
        var report = try report()
        let full = work.appending(path: "full"), empty = work.appending(path: "empty"), modules = ImportRule.modules(in: root.appending(path: "Packages/Toolkit/Sources"))
        say("构建完整应用…")
        let app = try release(of: root, into: full)
        say("构建空宿主…")
        // 只清空登记表的话，插件目标照样链接进来（实测只差几 KiB），所以在拷贝里连目标一起去掉。
        try? FileManager.default.removeItem(at: empty)
        try copyProject(to: empty)
        try Cutout.apply(Cutout.removed(keeping: [], modules: modules), to: empty)
        let host = try release(of: empty, into: empty.appending(path: "build"), xcconfig: "Config/EmptyHost.xcconfig")
        try shell("/usr/bin/codesign", ["--verify", "--strict", app.path])   // 体积按签名后的算
        report.bundle = try size(of: app, in: full)
        report.bundle?.emptyHost = try BundleSize.measure(host).total
        try save(report)
        return (app, host)
    }

    // MARK: 真机

    func run() throws {
        let given = options.url("app"), host = options.url("host"), rounds = try options.number("rounds", or: Cell.roundCount), redo = options["redo"]
        guard redo == nil || options["combos"] != nil else { throw StageError("--redo 要同时用 --combos 写明重测哪几个") }
        var chosen = try options.list("combos")?.map { id in
            guard let combo = combos.first(where: { $0.id == id }) else { throw StageError("没有组合 \(id)，用 list 查看") }
            return combo
        } ?? combos.filter { $0.blocked == nil }
        if let blocked = chosen.first(where: { $0.blocked != nil }) { throw StageError("\(blocked.title)：\(blocked.blocked!)") }
        // 空宿主是另一份构建，不能拿完整应用顶替。
        if given != nil, host == nil, chosen.contains(where: { $0.id == Matrix.emptyHost }) {
            guard options["combos"] == nil else { throw StageError("用 --app 时，空宿主要用 --host 另外指明") }
            say("没有 --host，这次不测空宿主")
            chosen.removeAll { $0.id == Matrix.emptyHost }
        }
        var report = try report()   // 构建之前先看能不能接着写、还差哪些
        if redo == nil {
            for combo in chosen where report.rounds(of: combo.id) >= rounds { say("\(combo.title) 已有 \(report.rounds(of: combo.id)) 轮，不重跑；要重测用 --redo 写明原因") }
            chosen.removeAll { report.rounds(of: $0.id) >= rounds }
        }
        guard !chosen.isEmpty, rounds > 0 else { throw StageError("没有要跑的") }
        let apps = try given.map { ($0, host ?? $0) } ?? build()
        report = try self.report()
        for combo in chosen {
            let bench = try Bench(app: combo.id == Matrix.emptyHost ? apps.1 : apps.0, warmup: options.number("warmup", or: Int(Round.settling)),
                                  seconds: options.number("seconds", or: Int(Round.window)), presses: options.number("presses", or: 100))
            try bench.checkAlone()
            if let redo, report.rounds(of: combo.id) > 0 { report.void(combo.id, because: redo) }
            for number in (report.rounds(of: combo.id) + 1)...rounds {
                say("\(combo.title)，第 \(number) 轮…")
                do { report.record(try bench.round(arguments: Matrix.launchArguments(enabling: combo.enabled, of: inventory)).mapValues { [$0] }, for: combo.id) } catch {
                    report.fail(combo.id, because: "第 \(number) 轮中断：\(error)")
                    try save(report)
                    throw error
                }
                try save(report)   // 每轮都存，中途停下不白跑
            }
        }
    }
    func sample() throws {
        guard let id = options["combo"], combos.contains(where: { $0.id == id }) else { throw StageError("要写明 --combo，用 list 查看") }
        guard let phase = options["phase"].flatMap(Phase.init) else { throw StageError("--phase 要写明 before（做任务之前）或 after（停下之后）") }
        let log = try options.all("log").map(Observation.parse), pid = try options.number("pid", or: 0)
        guard pid > 0 || !log.isEmpty else { throw StageError("--pid 与 --log 至少要有一个") }
        var report = try report(), round = try options.number("round", or: max(report.rounds(of: id, phase), 1))
        if pid > 0 {
            guard let path = SystemProcessProbe.path(of: Int32(pid)), let end = path.range(of: ".app/") else { throw StageError("--pid 要是一个正在运行的应用") }
            let bench = try Bench(app: URL(filePath: String(path[..<path.index(before: end.upperBound)])), warmup: options.number("warmup", or: Int(Round.settling)),
                                  seconds: options.number("seconds", or: Int(Round.window)), presses: 0)
            report.record(try bench.idle(Int32(pid)).mapValues { [$0] }, for: id, phase)
            round = report.rounds(of: id, phase)
        }
        report.observe(log.map { Observation(name: $0.name, value: $0.value, phase: phase, round: round) }, for: id)
        try save(report)
    }

    // MARK: 单独构建与输入

    private func fixed() throws -> Inventory.Fixed {
        guard let fixed = inventory.fixed.first(where: { $0.id == options["combo"] }) else { throw StageError("要写明 --combo，可用的有 \(inventory.fixed.map(\.id).joined(separator: "、"))") }
        return fixed
    }
    private func destination() throws -> URL {
        guard let folder = options.url("into") else { throw StageError("要写明 --into") }
        return folder
    }
    private func copyProject(to folder: URL) throws {
        try FileManager.default.createDirectory(at: folder.appending(path: "Packages/Toolkit"), withIntermediateDirectories: true)
        for path in ["App", "Config", "MacToolkit.xcodeproj", "Packages/Toolkit/Package.swift", "Packages/Toolkit/Sources", "Packages/Toolkit/Tests"] {
            try FileManager.default.copyItem(at: root.appending(path: path), to: folder.appending(path: path))
        }
    }
    func cut() throws {
        let into = try destination(), modules = ImportRule.modules(in: root.appending(path: "Packages/Toolkit/Sources"))
        let gone: Set<String>, wanted: Set<String>
        if let list = options.list("without") { gone = Set(list); wanted = [] } else {
            let fixed = try fixed()
            guard let keep = fixed.keep else { throw StageError("\(fixed.title)不用单独构建") }
            let missing = keep.filter { modules[$0] == nil }
            guard missing.isEmpty else { throw StageError("\(fixed.title)：未测，\(missing.joined(separator: "、")) 还没有交付") }
            gone = Cutout.removed(keeping: Set(keep), without: Set(fixed.without ?? []).intersection(modules.keys), modules: modules)
            wanted = Set(keep)
        }
        guard !FileManager.default.fileExists(atPath: into.path) else { throw StageError("\(into.path) 已存在，换一个空目录") }
        try copyProject(to: into)
        let left = try Cutout.apply(gone, to: into)
        guard left.isEmpty else { throw StageError("这些文件在登记之外导入了被去掉的目标：\(left.joined(separator: "、"))") }
        say("去掉 \(gone.sorted().joined(separator: "、"))，构建包与测试目标…")
        try shell("/usr/bin/swift", ["build", "--build-tests", "-j", "6", "--package-path", "Packages/Toolkit"], in: into, log: into.appending(path: "package.log"))
        say("构建应用…")
        let folder = into.appending(path: "build/stage/full"), size = try size(of: release(of: into, into: folder), in: folder)
        let kept = modules.keys.filter { size.modules[$0] != nil }.sorted()
        guard gone.isDisjoint(with: kept) else { throw StageError("链接映射里还有 \(gone.intersection(kept).sorted().joined(separator: "、"))") }
        guard wanted.isSubset(of: kept) else { throw StageError("该留下的没有链接进来：\(wanted.subtracting(kept).sorted().joined(separator: "、"))") }
        print("通过。应用 \(size.total) 字节，链接进来的目标：\(kept.joined(separator: " "))")
    }
    func inputs() async throws {
        let fixed = try fixed(), into = try destination()
        for input in inventory.inputs where fixed.inputs.contains(input.id) { say("生成 \(input.id)…"); try await Inputs.make(input, in: into) }
        for step in fixed.steps { print("· \(step)") }
    }
}
