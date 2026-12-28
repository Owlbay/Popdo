import Darwin
import Foundation

/// 认出并结束这一次更新打开的新版。只认命令行里带着这一次的参数的 Popdo，用户自己打开的不算。
enum UpdateProcess {
    static func isOurs(_ pid: pid_t, _ argument: String) -> Bool { isPopdo(pid) && arguments(of: pid).contains(argument) }   // 先看路径，读参数要慢得多
    static func all(_ argument: String) -> [pid_t] {
        var pids = [pid_t](repeating: 0, count: Int(proc_listallpids(nil, 0)) + 64)   // 量完到读之间还会多出几个
        let count = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.stride))
        return pids.prefix(max(0, Int(count))).filter { isOurs($0, argument) }
    }
    /// 先请它退出，不理就强行结束。返回真即确定一个都不在了。
    /// 只在它没报到时调用：那时它还没有启动任何功能，没有要保存的东西。
    static func stop(_ argument: String, patience: Duration = .seconds(2)) async -> Bool {
        for signal in [SIGTERM, SIGKILL] {
            let end = SuspendingClock.now + patience
            for pid in all(argument) { kill(pid, signal) }
            while !all(argument).isEmpty, .now < end { try? await Task.sleep(for: .milliseconds(20)) }
        }
        return all(argument).isEmpty
    }

    /// 只看末尾几段：带隔离标记的应用，系统可能从临时转移的位置运行它。
    private static func isPopdo(_ pid: pid_t) -> Bool {
        var path = [UInt8](repeating: 0, count: Int(MAXPATHLEN) * 4)
        let count = proc_pidpath(pid, &path, UInt32(path.count))
        return count > 0 && String(decoding: path.prefix(Int(count)), as: UTF8.self).contains("/\(UpdatePlace.name)/Contents/MacOS/")
    }
    /// 别的用户的进程读不到，得到空的。
    private static func arguments(of pid: pid_t) -> [String] {
        var name = [CTL_KERN, KERN_PROCARGS2, pid], size = 0
        guard sysctl(&name, 3, nil, &size, nil, 0) == 0, size > MemoryLayout<Int32>.size else { return [] }
        var bytes = [UInt8](repeating: 0, count: size)
        guard sysctl(&name, 3, &bytes, &size, nil, 0) == 0, size > MemoryLayout<Int32>.size else { return [] }
        // 开头是参数个数，然后是程序路径，再往后才是参数与环境变量，各以 0 结尾。
        let count = bytes.withUnsafeBytes { Int($0.loadUnaligned(as: Int32.self)) }
        let rest = bytes[MemoryLayout<Int32>.size..<size].drop { $0 != 0 }.drop { $0 == 0 }
        return rest.split(separator: 0, omittingEmptySubsequences: false).prefix(max(0, count)).map { String(decoding: $0, as: UTF8.self) }
    }
}
