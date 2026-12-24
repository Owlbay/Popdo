import Darwin
import Foundation

/// 进程的身份。pid 会被系统重新使用，要连同启动时刻一起认。
public struct ProcessKey: Hashable, Sendable {
    public var pid: Int32, start: UInt64
    public init(pid: Int32, start: UInt64) { self.pid = pid; self.start = start }
}
/// 某一刻的累计读数。
public struct Reading: Sendable, Equatable {
    public var key: ProcessKey
    /// physical footprint，不是 RSS。
    public var footprint: UInt64
    /// 用户态与内核态合计的单核秒，从进程启动算起。
    public var cpu: Double
    public var wakeups: UInt64
    /// 已经结束并被它回收的子孙进程一共用掉的。两次采样之间来去的进程只在这里留下痕迹。
    public var reapedCPU: Double, reapedWakeups: UInt64
    public init(_ key: ProcessKey, footprint: UInt64, cpu: Double, wakeups: UInt64, reapedCPU: Double = 0, reapedWakeups: UInt64 = 0) {
        self.key = key; self.footprint = footprint; self.cpu = cpu; self.wakeups = wakeups; self.reapedCPU = reapedCPU; self.reapedWakeups = reapedWakeups
    }
}

public protocol ProcessProbe {
    func children(of pid: Int32) -> [Int32]
    /// 可执行文件在这个目录里的全部进程。
    func processes(inside bundle: String) -> [Int32]
    /// 进程没了、不归本用户时为 nil。
    func read(_ pid: Int32) -> Reading?
}
extension ProcessProbe {
    /// 主进程、它的后代、以及应用包里别的可执行文件，每个进程只算一次。
    public func tree(of root: Int32, bundle: String?) -> [Reading] {
        var found: Set<Int32> = [], pending = [root] + (bundle.map(processes(inside:)) ?? [])
        while let pid = pending.popLast() { if found.insert(pid).inserted { pending += children(of: pid) } }
        return found.sorted().compactMap(read)
    }
}

/// 一段空闲窗口的账。先交一次起点读数，之后每秒交一次。
public struct Usage {
    private var base: [ProcessKey: Reading] = [:], last: [ProcessKey: Reading] = [:], alive: Set<ProcessKey> = []
    /// 每秒全部进程的 footprint 之和。
    public private(set) var memory: [Double?] = []

    public init(from readings: [Reading]) { for reading in readings { base[reading.key] = reading; last[reading.key] = reading; alive.insert(reading.key) } }
    public mutating func take(_ readings: [Reading]) {
        var seen: Set<ProcessKey> = [], total: UInt64 = 0
        for reading in readings where seen.insert(reading.key).inserted { total += reading.footprint; last[reading.key] = reading }
        memory.append(Double(total)); alive = seen
    }
    public var cpu: Double { total(\.cpu, \.reapedCPU) }
    public var wakeups: Double { total({ Double($0.wakeups) }, { Double($0.reapedWakeups) }) }
    /// 中途出现的从启动算起，中途退出的按最后一次读数。退出的多半又记在回收它的进程名下，两处取大的，既不重复也不漏掉短命的。
    private func total(_ own: (Reading) -> Double, _ reaped: (Reading) -> Double) -> Double {
        func grown(_ keys: some Sequence<ProcessKey>, _ value: (Reading) -> Double) -> Double { keys.reduce(0) { $0 + value(last[$1]!) - (base[$1].map(value) ?? 0) } }
        func whole(_ reading: Reading) -> Double { own(reading) + reaped(reading) }
        let ended = Set(last.keys).subtracting(alive)
        let beforeWindow = ended.reduce(0) { $0 + (base[$1].map(whole) ?? 0) }   // 回收时记的是它一生的，窗口之前那段不算
        return grown(alive, own) + max(grown(ended, whole), grown(alive, reaped) - beforeWindow)
    }
}

/// 只读系统的统计接口，不碰目标进程。
public struct SystemProcessProbe: ProcessProbe {
    /// mach 时间单位换成秒。Apple 芯片上一个单位不是一纳秒，直接当纳秒读会小约 42 倍。
    public static let secondsPerTick: Double = {
        var base = mach_timebase_info()
        mach_timebase_info(&base)
        return Double(base.numer) / Double(base.denom) / 1e9
    }()
    public init() {}

    public func children(of pid: Int32) -> [Int32] { Self.list { proc_listchildpids(pid, $0, $1) } }
    public func processes(inside bundle: String) -> [Int32] {
        guard let real = realpath(bundle, nil) else { return [] }
        defer { free(real) }
        let path = String(cString: real), prefix = path == "/" ? path : path + "/"
        return Self.list { proc_listallpids($0, $1) }.filter { Self.path(of: $0)?.hasPrefix(prefix) == true }
    }
    public func read(_ pid: Int32) -> Reading? {
        var info = rusage_info_v4()
        let status = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V4, $0) }
        }
        guard status == 0 else { return nil }
        return Reading(ProcessKey(pid: pid, start: info.ri_proc_start_abstime), footprint: info.ri_phys_footprint,
                       cpu: Double(info.ri_user_time + info.ri_system_time) * Self.secondsPerTick, wakeups: info.ri_pkg_idle_wkups + info.ri_interrupt_wkups,
                       reapedCPU: Double(info.ri_child_user_time + info.ri_child_system_time) * Self.secondsPerTick, reapedWakeups: info.ri_child_pkg_idle_wkups + info.ri_child_interrupt_wkups)
    }
    public static func path(of pid: Int32) -> String? {
        var buffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        return proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 ? buffer.withUnsafeBufferPointer { String(cString: $0.baseAddress!) } : nil
    }
    /// 两个列举接口都按个数返回，传空指针得到上限。
    private static func list(_ call: (UnsafeMutableRawPointer?, Int32) -> Int32) -> [Int32] {
        var pids = [Int32](repeating: 0, count: Int(max(call(nil, 0), 0)) + 64)
        let count = call(&pids, Int32(pids.count * MemoryLayout<Int32>.size))
        return pids.prefix(Int(max(count, 0))).filter { $0 > 0 }
    }
}
