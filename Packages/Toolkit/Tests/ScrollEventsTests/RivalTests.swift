import Foundation
@testable import ScrollEvents
import Testing
import ToolkitTestSupport

@MainActor private struct FakeTapList: ScrollTapList {
    var all: [ListedTap] = [], names: [Int32: String] = [:]
    func taps() -> [ListedTap] { all }
    func name(of pid: Int32) -> String? { names[pid] }
}
@MainActor @Suite struct 同类工具 {
    private func rivals(_ all: [ListedTap], _ names: [Int32: String]) -> [String] {
        ScrollCenter(kit: Rig().kit, events: FakeSystemEvents(), list: FakeTapList(all: all, names: names)).rivals()
    }

    @Test func 只留别的进程_可改写_开着_收滚轮的() {
        let names: [Int32: String] = [1: "甲", 2: "乙", 3: "丙", 4: "丁", getpid(): "自己"]
        #expect(rivals([ListedTap(pid: 1, canChange: false), ListedTap(pid: 2, isOn: false), ListedTap(pid: 3, takesScroll: false), ListedTap(pid: getpid()), ListedTap(pid: 4)], names) == ["丁"])
        #expect(rivals([], names).isEmpty)
    }
    @Test func 没有应用名称的不算_一个应用装几个只算一次() {
        #expect(rivals([ListedTap(pid: 9), ListedTap(pid: 1), ListedTap(pid: 1), ListedTap(pid: 2), ListedTap(pid: 3)], [1: "甲", 2: "乙", 3: "甲", 8: ""]) == ["甲", "乙"])
        #expect(rivals([ListedTap(pid: 8)], [8: ""]).isEmpty)
    }
    /// 只读，不改别人的，也不建自己的。有哪些应用因机器而异，只看读得到、自己不在里面。
    @Test func 系统那一份读得到() {
        let taps = SystemTapList().taps()
        #expect(taps.allSatisfy { $0.pid > 0 } && !taps.contains { $0.pid == getpid() })
        #expect(SystemTapList().name(of: -1) == nil)
    }
}
