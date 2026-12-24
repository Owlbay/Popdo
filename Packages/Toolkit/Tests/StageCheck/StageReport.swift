import CryptoKit
import Foundation

/// 重任务之前还是之后。没有任务的组合只有「之前」，也就是平常的空闲。
public enum Phase: String, Codable, Sendable { case before, after }

/// 照步骤操作时记下的一项：活动归属、残留、峰值、耗时。
public struct Observation: Codable, Sendable, Equatable {
    public var name: String, value: String, phase: Phase, round: Int
    public init(name: String, value: String, phase: Phase, round: Int) { self.name = name; self.value = value; self.phase = phase; self.round = round }
    /// 每个组合都要有的几项（A23、A34），没填就写未测。
    public static let required = ["活动归属", "残留任务", "临时文件"]
    var text: String { "\(phase == .after ? "任务后" : "")第 \(round) 轮：\(value.replacing("|", with: "\\|").replacing("\n", with: " "))" }

    /// `名称=内容`。
    public static func parse(_ text: String) throws -> (name: String, value: String) {
        let parts = text.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
        guard parts.count == 2, parts.allSatisfy({ !$0.isEmpty }) else { throw StageError("--log 要写成 名称=内容，这里是「\(text)」") }
        return (parts[0], parts[1])
    }
}

/// 一个阶段的报告。只有计数、时长、字节与组件 ID，不含任何内容、路径或用户信息。
public struct StageReport: Codable, Sendable {
    public struct Row: Codable, Sendable {
        public var id: String, title: String, enabled: [String]
        public var cells: [Metric: Cell]
        /// 做完重任务、停下 120 秒之后的空闲，与 `cells` 对照。
        public var after: [Metric: Cell] = [:]
        public var observations: [Observation] = []
        public var voided: [Voided] = []
        public init(_ combo: Combo, untested reason: String) {
            id = combo.id; title = combo.title; enabled = combo.enabled
            cells = Dictionary(uniqueKeysWithValues: Metric.allCases.map { ($0, Cell(untested: combo.blocked ?? reason)) })
        }
    }
    /// 不再算数的几轮。原样留着并写明原因，重测不能抹掉上一次的结果（9.4 节「不删样重算」）。
    public struct Voided: Codable, Sendable {
        public var reason: String, date: Date
        public var cells: [Metric: Cell], after: [Metric: Cell], observations: [Observation]
    }
    public struct Step: Codable, Sendable { public var title: String, steps: [String], limit: Int, test: String?, reason: String? }

    public var stage: String, version: String, commit: String, date: Date
    public var environment: Environment, source: Source
    /// 屏幕录制、辅助功能等权限当时给没给，外接服务与语言包的情况，由跑的人填。
    public var notes: [String]
    public var bundle: BundleSize?
    public var rows: [Row], steps: [Step]

    /// 没有样本的格一律写明原因，不留空。
    public init(stage: String, version: String, commit: String, date: Date = .now, environment: Environment, source: Source, notes: [String] = [],
                inventory: Inventory, delivered: Set<String>, untested reason: String = "这次没有跑") {
        self.stage = stage; self.version = version; self.commit = commit; self.date = date
        self.environment = environment; self.source = source; self.notes = notes
        rows = Matrix.combos(inventory, delivered: delivered).map { Row($0, untested: reason) }
        steps = inventory.flows.map { Step(title: $0.title, steps: $0.steps, limit: $0.limit, test: $0.test, reason: inventory.isDelivered($0.component, delivered) ? nil : "未交付") }
    }

    // MARK: 记样本

    private mutating func change(_ combo: String, _ edit: (inout Row) -> Void) {
        if let index = rows.firstIndex(where: { $0.id == combo }) { edit(&rows[index]) }
    }
    /// 只往后加，不替换已有的轮次。
    public mutating func record(_ rounds: [Metric: [Round]], for combo: String, _ phase: Phase = .before) {
        let path = phase == .before ? \Row.cells : \Row.after
        change(combo) { row in
            for (metric, rounds) in rounds where !rounds.isEmpty { row[keyPath: path][metric] = Cell(rounds: (row[keyPath: path][metric]?.rounds ?? []) + rounds) }
        }
    }
    public mutating func observe(_ observations: [Observation], for combo: String) { change(combo) { $0.observations += observations } }
    public func rounds(of combo: String, _ phase: Phase = .before) -> Int {
        rows.first { $0.id == combo }.map { (phase == .before ? $0.cells : $0.after).values.map(\.rounds.count).max() ?? 0 } ?? 0
    }
    /// 把这个组合已有的样本与记录移到作废里，接着可以从第 1 轮重测。
    public mutating func void(_ combo: String, because reason: String, date: Date = .now) {
        change(combo) { row in
            row.voided.append(Voided(reason: reason, date: date, cells: row.cells.filter { !$1.rounds.isEmpty }, after: row.after, observations: row.observations))
            row.cells = row.cells.mapValues { $0.rounds.isEmpty ? $0 : Cell(untested: "作废后还没有重测") }
            row.after = [:]; row.observations = []
        }
    }
    /// 一轮中途失败，没有留下样本；失败本身要看得到，已有的几轮照旧算数。
    public mutating func fail(_ combo: String, because reason: String, date: Date = .now) {
        change(combo) { $0.voided.append(Voided(reason: reason, date: date, cells: [:], after: [:], observations: [])) }
    }

    /// 接着上次存下的那份写。版本、设备或来源不同的数字不能放进同一份：旧的有样本就拒绝，没有就从头写。
    public mutating func resume(_ old: StageReport) throws {
        guard old.commit == commit, old.environment == environment, old.source == source else {
            guard old.rows.allSatisfy({ $0.voided.isEmpty && $0.observations.isEmpty && $0.after.isEmpty && $0.cells.values.allSatisfy(\.rounds.isEmpty) }) else {
                throw StageError("已有另一版本、另一设备或另一来源的样本（\(old.commit)，现在是 \(commit)）")
            }
            return
        }
        bundle = old.bundle
        notes = old.notes + notes.filter { !old.notes.contains($0) }
        for row in old.rows {
            change(row.id) {
                $0.cells.merge(row.cells.filter { !$1.rounds.isEmpty }) { $1 }
                $0.after = row.after; $0.observations = row.observations; $0.voided = row.voided
            }
        }
    }
    /// 提交号；有没提交的改动时带上改动的指纹，两份不同的代码不会被当成同一版本。
    public static func revision(_ commit: String, changes: Data) -> String {
        changes.isEmpty ? commit : "\(commit)-dirty.\(SHA256.hash(data: changes).prefix(4).map { String(format: "%02x", $0) }.joined())"
    }

    public func verdict(_ row: Row, _ metric: Metric) -> Verdict {
        (row.cells[metric] ?? Cell(untested: "没有这一项")).verdict(metric, source: source, environment: environment, isJudged: row.id == Matrix.recommended)
    }
    public var bundleVerdict: Verdict {
        guard let bundle else { return .untested("没有构建") }
        if source == .standIn { return .standIn }
        if let difference = environment.difference { return .recorded(difference) }
        return bundle.total <= BundleSize.budget ? .pass : .fail("超出 \(Self.mib(BundleSize.budget))")
    }

    // MARK: 版本增量（LIT-05）

    /// 与上一份的差值，逐项列来源。推荐配置比上次少开了东西也写出来：不能靠关掉新功能换数字。
    public func changes(since old: StageReport) -> [String] {
        var lines: [String] = []
        if let bundle, let before = old.bundle {
            lines.append("安装体积 \(Self.delta(bundle.total - before.total))，其中图标 \(Self.delta(bundle.icons - before.icons))")
            lines += Set(bundle.modules.keys).union(before.modules.keys).map { ($0, bundle.modules[$0, default: 0] - before.modules[$0, default: 0]) }
                .filter { $0.1 != 0 }.sorted { (-abs($0.1), $0.0) < (-abs($1.1), $1.0) }
                .map { "　\($0.0) \(Self.delta($0.1))\(before.modules[$0.0] == nil ? "（新增）" : bundle.modules[$0.0] == nil ? "（去掉）" : "")" }
        }
        for row in rows {
            guard let previous = old.rows.first(where: { $0.id == row.id }) else { continue }
            let added = Set(row.enabled).subtracting(previous.enabled).sorted(), dropped = Set(previous.enabled).subtracting(row.enabled).sorted()
            if row.id == Matrix.recommended, !added.isEmpty || !dropped.isEmpty {
                lines.append("\(row.title)的开启项" + (added.isEmpty ? "" : " 新增 \(added.joined(separator: "、"))") + (dropped.isEmpty ? "" : " 减少 \(dropped.joined(separator: "、"))"))
            }
            let values = Metric.allCases.compactMap { metric -> String? in
                guard let now = row.cells[metric]?.typical(metric), let then = previous.cells[metric]?.typical(metric) else { return nil }
                return "\(metric.title) \(now < then ? "−" : "+")\(metric.text(abs(now - then)))"
            }
            if !values.isEmpty { lines.append(isComparable(to: old) ? "\(row.title)：\(values.joined(separator: "，"))" : "\(row.title)：设备或样本来源不同，不比较") }
        }
        return lines
    }
    /// 同一台设备、同一种来源的数字才能相减。
    func isComparable(to old: StageReport) -> Bool { environment == old.environment && source == old.source }

    // MARK: 给人看的一份

    public func markdown(since old: StageReport? = nil) -> String {
        func table(_ head: [String], _ rows: [[String]]) -> [String] {
            ["| " + head.joined(separator: " | ") + " |", "|" + String(repeating: "---|", count: head.count)] + rows.map { "| " + $0.joined(separator: " | ") + " |" } + [""]
        }
        var lines = ["# \(stage) 检查报告", "",
                     "版本 \(version)（\(commit)），\(date.formatted(.iso8601.year().month().day()))。\(environment.chip)，\(environment.memoryGiB) GB，macOS \(environment.system)，\(environment.power)\(environment.isLowPower ? "，低电量模式" : "")，\(environment.display)。"]
        if source == .standIn { lines.append("**样本来自替身，不算真机结果。**") }
        lines += notes.map { "- \($0)" } + ["", "## 安装体积", ""]
        if let bundle {
            lines += table(["项", "大小", "结论"], [["整个应用", Self.mib(bundle.total), bundleVerdict.text], ["图标资源", Self.mib(bundle.icons), ""],
                                                ["空宿主构建", bundle.emptyHost.map(Self.mib) ?? "未测", bundle.emptyHost.map { "插件带来 \(Self.delta(bundle.total - $0))" } ?? ""]])
            lines += table(["模块", "可执行文件里的字节"], bundle.modules.sorted { ($1.value, $0.key) < ($0.value, $1.key) }.map { [$0.key, Self.kib($0.value)] })
        } else { lines += [bundleVerdict.text, ""] }
        lines += ["## 开关组合", ""]
        lines += table(["组合"] + Metric.allCases.map(\.title) + Observation.required, rows.map { row in
            let verdicts = Metric.allCases.map { verdict(row, $0).text }, title = row.title + (row.voided.isEmpty ? "" : "（有作废的样本，见下）")
            // 整行都是同一个原因时只写一次。
            if row.cells.values.allSatisfy(\.rounds.isEmpty), row.observations.isEmpty, Set(verdicts).count == 1 {
                return [title, verdicts[0]] + Array(repeating: "", count: verdicts.count - 1 + Observation.required.count)
            }
            return [title] + zip(Metric.allCases, verdicts).map { metric, text in
                let summary = row.cells[metric]?.summary(metric) ?? ""
                return summary.isEmpty ? text : "\(summary)<br>\(text)"
            } + Observation.required.map { name in
                let found = row.observations.filter { $0.name == name }
                return found.isEmpty ? "未测" : found.map(\.text).joined(separator: "<br>")
            }
        })
        let tasks = rows.filter { !$0.after.isEmpty }
        if !tasks.isEmpty {
            lines += ["## 重任务前后", ""]
            lines += table(["组合", "指标", "任务前", "停下后各轮", "差值", "说明"], tasks.flatMap { row in
                Metric.allCases.compactMap { metric -> [String]? in
                    guard let after = row.after[metric] else { return nil }
                    let before = row.cells[metric], then = before?.typical(metric), now = after.typical(metric)
                    return [row.title, metric.title, before.flatMap { $0.rounds.isEmpty ? nil : $0.summary(metric) } ?? "未测", after.summary(metric),
                            now.flatMap { now in then.map { "\(now < $0 ? "−" : "+")\(metric.text(abs(now - $0)))" } } ?? "未测",
                            after.verdict(metric, source: source, environment: environment, isJudged: false).text]
                }
            })
        }
        let extras = rows.flatMap { row in row.observations.filter { !Observation.required.contains($0.name) }.map { "- \(row.title)，\($0.name)，\($0.text)" } }
        if !extras.isEmpty { lines += ["## 照步骤记下的", ""] + extras + [""] }
        let voided = rows.flatMap { row in
            row.voided.map { old in
                let values = [("", old.cells), ("任务后", old.after)].flatMap { phase, cells in
                    Metric.allCases.compactMap { metric in cells[metric].map { "\(phase)\(metric.title) \($0.summary(metric))" } }
                } + old.observations.map { "\($0.name)，\($0.text)" }
                return "- \(row.title)，\(old.date.formatted(.iso8601.year().month().day()))，\(old.reason)" + (values.isEmpty ? "" : "。\(values.joined(separator: "；"))")
            }
        }
        if !voided.isEmpty { lines += ["## 作废的样本", ""] + voided + [""] }
        lines += ["## 动作步数", ""]
        lines += table(["动作", "步骤", "步数", "上限", "依据"], steps.map { [$0.title, $0.steps.joined(separator: " → "), "\($0.steps.count)", "\($0.limit)", $0.reason.map { "未测：\($0)" } ?? $0.test ?? "未测：没有对应的测试"] })
        if let old {
            lines += ["## 与 \(old.stage)（\(old.commit)）相比", ""]
            let changes = changes(since: old)
            lines += (changes.isEmpty ? ["没有可比的数字。"] : changes.map { "- \($0)" }) + [""]
        }
        return lines.joined(separator: "\n")
    }
    static func mib(_ bytes: Int) -> String { String(format: "%.2f MiB", Double(bytes) / 1_048_576) }
    static func kib(_ bytes: Int) -> String { String(format: "%.1f KiB", Double(bytes) / 1024) }
    static func delta(_ bytes: Int) -> String { (bytes < 0 ? "−" : "+") + kib(abs(bytes)) }

    public init(contentsOf url: URL) throws {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        self = try decoder.decode(Self.self, from: Data(contentsOf: url))
    }
    /// 写成 `<阶段>.json` 与由它生成的 `<阶段>.md`。
    public func write(to folder: URL, since old: StageReport? = nil) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try encoder.encode(self).write(to: folder.appending(path: "\(stage).json"))
        try markdown(since: old).write(to: folder.appending(path: "\(stage).md"), atomically: true, encoding: .utf8)
    }
}
