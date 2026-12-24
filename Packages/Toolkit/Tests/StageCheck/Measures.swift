import Foundation

/// 要机器跑起来才有的指标。体积见 `BundleSize`，动作步数见 `Inventory.Flow`。
public enum Metric: String, Codable, Sendable, CaseIterable, CodingKeyRepresentable {
    case firstOpen, memory, cpu, wakeups, wake

    public var title: String {
        switch self {
        case .firstOpen: "首次打开"
        case .memory: "内存中位数"
        case .cpu: "CPU 累计"
        case .wakeups: "唤醒次数"
        case .wake: "面板唤起 P95"
        }
    }
    /// 一轮该有几个样本。
    public var samplesPerRound: Int { switch self { case .memory: 600; case .wake: 100; default: 1 } }
    /// 建议目标（9.2 节），没有预算的为 nil。单位同 `Round.values`。
    public var budget: Double? {
        switch self {
        case .memory: 80 * 1_048_576
        case .cpu: 3
        case .wake: 120
        case .firstOpen, .wakeups: nil
        }
    }
    public func text(_ value: Double) -> String {
        switch self {
        case .firstOpen, .wake: String(format: "%.1f 毫秒", value)
        case .memory: String(format: "%.1f MiB", value / 1_048_576)
        case .cpu: String(format: "%.2f 单核秒", value)
        case .wakeups: String(format: "%.0f 次", value)
        }
    }
}

/// 一轮的原始样本，原样留在报告里，超时的也不删。
public struct Round: Codable, Sendable, Equatable {
    /// 毫秒、字节、单核秒或次数；nil 是到时限还没就绪。
    public var values: [Double?]
    /// 空闲窗口的实际长度，CPU 与唤醒按它核对；其他指标为 nil。
    public var seconds: Double?
    /// 空闲窗口之前实际稳定了多久，秒；其他指标为 nil。
    public var warmup: Double?
    public init(_ values: [Double?], seconds: Double? = nil, warmup: Double? = nil) { self.values = values; self.seconds = seconds; self.warmup = warmup }

    /// 唤起超过这么久就算没就绪。
    public static let timeout = 2000.0
    public static let window = 600.0
    /// 采样前至少稳定这么久（9.2 节）。
    public static let settling = 120.0

    /// 唤起取升序第 95%（100 个里的第 95 个），内存取中位数，其余是唯一的那个数。没就绪的排在最后；结果落在它上面时为 nil。
    public func statistic(_ metric: Metric) -> Double? {
        let sorted = values.map { $0 ?? .infinity }.sorted()
        guard !sorted.isEmpty else { return nil }
        let value = switch metric {
        case .wake: sorted[(sorted.count * 95 + 99) / 100 - 1]
        default: (sorted[(sorted.count - 1) / 2] + sorted[sorted.count / 2]) / 2
        }
        return value.isFinite ? value : nil
    }
    public func timeouts(_ metric: Metric) -> Int { metric == .wake ? values.count { ($0 ?? .infinity) > Self.timeout } : 0 }

    /// 样本不足或窗口不对时的说明；齐全为 nil。
    func shortage(_ metric: Metric) -> String? {
        if values.count != metric.samplesPerRound { return "每轮要 \(metric.samplesPerRound) 个样本，这轮 \(values.count) 个" }
        guard [.memory, .cpu, .wakeups].contains(metric) else { return nil }
        if abs((seconds ?? 0) - Self.window) > 5 { return "空闲窗口要 \(Int(Self.window)) 秒，这轮 \(Int(seconds ?? 0)) 秒" }
        if (warmup ?? 0) < Self.settling { return "采样前要稳定 \(Int(Self.settling)) 秒，这轮 \(Int(warmup ?? 0)) 秒" }
        return nil
    }
    func passes(_ metric: Metric) -> Bool {
        guard let budget = metric.budget, timeouts(metric) == 0, let value = statistic(metric) else { return false }
        return value <= budget
    }
}

/// 样本从哪来。替身只用来验证检查方法，永远不算通过。
public enum Source: String, Codable, Sendable { case device, standIn }

public enum Verdict: Equatable, Sendable {
    case pass, fail(String), recorded(String), standIn, untested(String)
    public var text: String {
        switch self {
        case .pass: "达标"
        case .fail(let why): "不达标：\(why)"
        case .recorded(let why): "只记数值：\(why)"
        case .standIn: "替身"
        case .untested(let why): "未测：\(why)"
        }
    }
}

/// 一个组合的一项指标。
public struct Cell: Codable, Sendable, Equatable {
    public var rounds: [Round]
    /// 没有样本的原因。
    public var reason: String?
    public init(rounds: [Round]) { self.rounds = rounds }
    public init(untested reason: String) { rounds = []; self.reason = reason }

    public static let roundCount = 3

    /// 三轮都过才达标，不取平均、不删样重算。
    /// - Parameter isJudged: 只有推荐配置拿来对照预算，其他组合单独报告（9.4 节「建议判定方法」）。
    public func verdict(_ metric: Metric, source: Source, environment: Environment, isJudged: Bool) -> Verdict {
        guard !rounds.isEmpty else { return .untested(reason ?? "没有样本") }
        if source == .standIn { return .standIn }
        if let shortage = rounds.lazy.compactMap({ $0.shortage(metric) }).first { return .recorded(shortage) }
        if let difference = environment.difference { return .recorded(difference) }
        if metric.budget == nil { return .recorded("没有预算") }
        if !isJudged { return .recorded("预算只对推荐配置") }
        // 轮数只管判定用的那一档：重任务本来就要连做五轮。
        if rounds.count < Self.roundCount { return .recorded("要 \(Self.roundCount) 轮，只有 \(rounds.count) 轮") }
        if rounds.count > Self.roundCount { return .recorded("按 \(Self.roundCount) 轮判定，这里有 \(rounds.count) 轮") }
        let bad = rounds.enumerated().filter { !$1.passes(metric) }.map { "第 \($0 + 1) 轮\($1.timeouts(metric) > 0 ? "超时 \($1.timeouts(metric)) 次" : "超出 \(metric.text(metric.budget!))")" }
        return bad.isEmpty ? .pass : .fail(bad.joined(separator: "，"))
    }
    /// 各轮的结果，例如「71.2 / 70.8 / 71.0」；这一轮落在超时上的写「超时」。
    public func summary(_ metric: Metric) -> String { rounds.map { $0.statistic(metric).map(metric.text) ?? "超时" }.joined(separator: " / ") }
    /// 跨版本对照用的一个数：三轮结果的中间那个。
    public func typical(_ metric: Metric) -> Double? { rounds.isEmpty ? nil : Round(rounds.map { $0.statistic(metric) }).statistic(.memory) }
}

/// 在哪台机器上测的。
public struct Environment: Codable, Sendable, Equatable {
    public var chip: String, memoryGiB: Int, system: String, isLowPower: Bool
    /// 供电与显示器，只供对照时核对。
    public var power: String, display: String
    public init(chip: String, memoryGiB: Int, system: String, isLowPower: Bool = false, power: String = "", display: String = "") {
        self.chip = chip; self.memoryGiB = memoryGiB; self.system = system; self.isLowPower = isLowPower; self.power = power; self.display = display
    }
    /// 基准机（9.2 节）。
    public static let baseline = Environment(chip: "Apple M1", memoryGiB: 8, system: "15")

    /// 与基准机哪里不同；相同为 nil。不同时只记数值，不判达标。
    public var difference: String? {
        var parts: [String] = []
        if chip != Self.baseline.chip { parts.append(chip) }
        if memoryGiB != Self.baseline.memoryGiB { parts.append("\(memoryGiB) GB 内存") }
        if system.split(separator: ".").first.map(String.init) != Self.baseline.system { parts.append("macOS \(system)") }
        if isLowPower { parts.append("低电量模式") }
        return parts.isEmpty ? nil : "不是基准机（\(parts.joined(separator: "、"))）"
    }
}
