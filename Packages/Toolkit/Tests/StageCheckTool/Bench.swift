import CoreGraphics
import Foundation
import StageCheck

/// 启动真实应用并测一轮。采样全在应用之外。
struct Bench {
    var app: URL, warmup: Int, seconds: Int, presses: Int
    let probe = SystemProcessProbe()

    private var executable: URL {
        get throws {
            guard let name = NSDictionary(contentsOf: app.appending(path: "Contents/Info.plist"))?["CFBundleExecutable"] as? String else { throw StageError("\(app.path) 不是应用") }
            return app.appending(path: "Contents/MacOS/\(name)")
        }
    }
    /// 已经有一份在运行时不能测：单实例锁会让新的一份立刻退出，按键也会发给用户正在用的那份。
    func checkAlone() throws {
        let name = try "/" + app.lastPathComponent + "/Contents/MacOS/" + executable.lastPathComponent
        if let other = probe.processes(inside: "/").first(where: { SystemProcessProbe.path(of: $0)?.hasSuffix(name) == true }) {
            throw StageError("应用正在运行（进程 \(other)），先退出它再测")
        }
    }

    func round(arguments: [String]) throws -> [Metric: Round] {
        try checkAlone()
        let marks = try SignpostStream(), process = Process()
        process.executableURL = try executable
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice; process.standardError = FileHandle.nullDevice
        try process.run()
        defer { process.terminate(); process.waitUntilExit() }
        let pid = process.processIdentifier
        guard let start = probe.read(pid)?.key.start else { throw StageError("应用没有启动") }
        let ready = marks.wait(Signpost.menuReady, "event", from: pid, after: start, timeout: 30)
        guard process.isRunning else { throw StageError("应用启动后自己退出了") }
        var result: [Metric: Round] = [.firstOpen: Round([ready.map { Self.milliseconds(from: start, to: $0.time) }])]
        result.merge(try idle(pid)) { $1 }
        if presses > 0, let wake = wake(pid, marks) { result[.wake] = wake }
        return result
    }
    /// 先稳定一段，再开空闲窗口：起点读一次，之后每秒一次。按绝对时刻排，采样自己的耗时不会越积越多。
    func idle(_ pid: Int32) throws -> [Metric: Round] {
        let clock = ContinuousClock(), launch = clock.now
        Thread.sleep(forTimeInterval: Double(warmup))
        let settled = (clock.now - launch) / .seconds(1)
        guard let root = probe.read(pid) else { throw StageError("进程 \(pid) 不在，或不归当前用户") }
        var usage = Usage(from: probe.tree(of: pid, bundle: app.path))
        let begin = clock.now
        for second in 1...max(seconds, 1) {
            Thread.sleep(forTimeInterval: max(0, (clock.now.duration(to: begin + .seconds(second))) / .seconds(1)))
            let readings = probe.tree(of: pid, bundle: app.path)
            guard readings.contains(where: { $0.key == root.key }) else { throw StageError("采样到第 \(second) 秒时应用退出了，这一轮作废") }
            usage.take(readings)
        }
        let window = (clock.now - begin) / .seconds(1)
        return [.memory: usage.memory, .cpu: [usage.cpu], .wakeups: [usage.wakeups]].mapValues { Round($0, seconds: window, warmup: settled) }
    }

    /// 真的发主热键：从发出按键起，到搜索框画好并拿到键盘为止。先预热一次，不计。
    private func wake(_ pid: Int32, _ marks: SignpostStream) -> Round? {
        guard CGPreflightPostEventAccess() else { say("　没有「辅助功能」权限，发不了按键，面板唤起记为未测"); return nil }
        var values: [Double?] = []
        for press in 0...presses {
            let sent = mach_absolute_time()
            Self.press(CGKeyCode(Matrix.searchKey.keyCode), [.maskCommand, .maskControl])
            // 多等半秒：日志送到这里要时间，路标自己带着时刻，晚收到不影响数值。
            let shown = marks.wait(Signpost.wake, "end", from: pid, after: sent, timeout: Round.timeout / 1000 + 0.5)
            if press > 0 { values.append(shown.map { Self.milliseconds(from: sent, to: $0.time) }) }
            Self.press(53, [])   // Esc
            Thread.sleep(forTimeInterval: 2)
        }
        return Round(values)
    }
    private static func press(_ key: CGKeyCode, _ flags: CGEventFlags) {
        for isDown in [true, false] {
            let event = CGEvent(keyboardEventSource: nil, virtualKey: key, keyDown: isDown)
            event?.flags = flags
            event?.post(tap: .cghidEventTap)
        }
    }
    private static func milliseconds(from start: UInt64, to end: UInt64) -> Double { (Double(end) - Double(start)) * SystemProcessProbe.secondsPerTick * 1000 }
}
