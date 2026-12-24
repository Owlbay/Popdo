import AppKit
import Contracts
import notify
@testable import ResourcePressure
import Testing
import ToolkitTestSupport

@MainActor @Suite struct 系统压力 {
    private final class Readings { var thermal = ProcessInfo.ThermalState.nominal, isMemoryTight = false, thermalReads = 0 }
    private let local = NotificationCenter(), workspace = NotificationCenter(), readings = Readings()
    private let lowDisk = "local.mactoolkit.test.\(UUID().uuidString)"
    private func source() -> SystemPressure {
        SystemPressure(local: local, workspace: workspace, lowDisk: lowDisk,
                       thermal: { [readings] in readings.thermalReads += 1; return readings.thermal }, isMemoryTightNow: { [readings] in readings.isMemoryTight })
    }

    @Test func 有人订阅才监听_最后一个离开就撤掉() async {
        let pressure = source()
        #expect(!pressure.isListening)
        var first = 0, second = 0
        let a = pressure.observe { first += 1 }, b = pressure.observe { second += 1 }
        local.post(name: ProcessInfo.thermalStateDidChangeNotification, object: nil)
        workspace.post(name: NSWorkspace.didActivateApplicationNotification, object: nil)
        #expect(first == 2 && second == 2)
        a.cancel(); a.cancel()
        notify_post(lowDisk)
        #expect(await eventually { second == 3 } && first == 2)
        b.cancel()
        #expect(!pressure.isListening)
        workspace.post(name: NSWorkspace.didActivateApplicationNotification, object: nil); notify_post(lowDisk)
        try? await Task.sleep(for: .milliseconds(20))
        #expect(second == 3)
        let c = pressure.observe { second += 1 }; #expect(pressure.isListening); c.cancel()
    }

    @Test func 内存与发热各自判断_开始监听时已经紧张也认得() {
        let pressure = source()
        readings.isMemoryTight = true
        let watch = pressure.observe {}
        #expect(readings.thermalReads == 1)                               // 不先读，系统不发发热通知
        #expect(pressure.tight == [.memory])
        for (state, isTight) in [(ProcessInfo.ThermalState.fair, false), (.serious, true), (.critical, true), (.nominal, false)] {
            readings.thermal = state
            #expect(pressure.tight.contains(.thermal) == isTight)
        }
        pressure.memoryChanged(isTight: false)
        #expect(pressure.tight.isEmpty)
        watch.cancel()
    }

    @Test func 真实系统读得到空间_目录还没建也行_查不到不当成满() throws {
        let pressure = SystemPressure(), place = FileManager.default.temporaryDirectory.appending(path: "没有/这个/目录")
        let plain = try #require(pressure.freeSpace(at: place, purgeable: false)), all = pressure.freeSpace(at: place, purgeable: true)
        #expect(plain > 0 && all.map { $0 > 0 } ?? true)
        #expect(pressure.volume(of: place) != nil && pressure.volume(of: place) == pressure.volume(of: .homeDirectory))
        #expect(pressure.volume(of: URL(filePath: "/dev")) != pressure.volume(of: place))         // 另一个卷
        let watch = pressure.observe {}                                   // 真的向系统注册再撤掉
        #expect(pressure.isListening)
        _ = pressure.tight
        watch.cancel()
        #expect(!pressure.isListening)
    }
}
