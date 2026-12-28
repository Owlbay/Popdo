import Contracts
import Foundation
@testable import MouseScroll
import ScrollEvents
import Testing
import ToolkitTestSupport

/// 规格第 2 节次序表。1 至 4（正在关闭、自己发的、触控板与连续滚动、零位移）由服务先放行，不会问到组件，用例在 ScrollEventsTests。
@Suite struct 次序表 {
    private let both: ScrollAxes = [.vertical, .horizontal]
    private func decide(_ settings: MouseScrollSettings, _ sample: ScrollSample) -> ScrollDecision { ScrollRules(settings).decide(sample) }
    private func app(_ id: String?, path: String? = nil) -> ScrollTarget { ScrollTarget(pid: 7, bundleID: id, path: path, isKnown: true) }

    @Test(arguments: ["com.apple.dock", "com.apple.ScreenContinuity"]) func 第5条_程序坞与iPhone镜像不反转(_ id: String) {
        #expect(decide(.flipping, sample(app(id))) == ScrollDecision())
    }
    @Test func 第6条_排除的应用不反转() {
        let settings = MouseScrollSettings.with {
            $0.flips = true
            $0.excluded = [ExcludedApp(bundleID: "test.game", path: "/game", name: "游戏"), ExcludedApp(path: "/bin/tool", name: "工具")]
        }
        #expect(decide(settings, sample(app("test.game", path: "/搬到别处了"))) == ScrollDecision())
        #expect(decide(settings, sample(app(nil, path: "/bin/tool"))) == ScrollDecision())
        // 有标识的只按标识认，同一个路径上换了别的应用不算。
        #expect(decide(settings, sample(app("test.other", path: "/game"))).flip == both && decide(settings, sample(app("test.other", path: "/bin/tool"))).flip == both)
        #expect(decide(settings, sample(app(nil, path: "/game"))).flip == both)
    }
    @Test func 第7条_其余的照反转方向改写两个轴() {
        #expect(decide(.flipping, sample()) == ScrollDecision(flip: both))
        #expect(decide(MouseScrollSettings(), sample()) == ScrollDecision())
        // 自己的窗口与别的应用一样。
        #expect(decide(.flipping, sample(ScrollTarget(pid: getpid(), bundleID: "local.popdo", isKnown: true))).flip == both)
    }
    @Test func 第8条_按着修饰键_或还没查到是哪个应用_照样反转() {
        for keys in [ScrollModifiers.command, .control, [.command, .shift]] { #expect(decide(.flipping, sample(modifiers: keys)) == ScrollDecision(flip: both)) }
        #expect(decide(.flipping, sample(ScrollTarget(pid: 42))) == ScrollDecision(flip: both))
        // 还没查到时不当成排除的。
        let settings = MouseScrollSettings.with { $0.flips = true; $0.excluded = [ExcludedApp(bundleID: "test.notes", path: nil, name: "备忘录")] }
        #expect(decide(settings, sample(ScrollTarget(pid: 42))).flip == both && decide(settings, sample()).flip.isEmpty)
    }
    /// 接过来做平滑由 T08 接上，在那之前存着的「平滑」不起作用。
    @Test func 第9条与第10条_现在一律改好放行() {
        #expect(decide(.with { $0.flips = true; $0.smooths = true }, sample()) == ScrollDecision(flip: both))
        #expect(decide(.with { $0.smooths = true }, sample()) == ScrollDecision())
    }
}

@Suite struct 滚动设置 {
    private func read(_ json: String) throws -> MouseScrollSettings { try JSONDecoder().decode(MouseScrollSettings.self, from: Data(json.utf8)) }

    @Test func 缺的_坏的取默认_越界的夹回来() throws {
        #expect(try read("{}") == MouseScrollSettings())
        // 没有「平滑」这一项的按关处理。
        #expect(try read(#"{"flips": true}"#) == .flipping)
        #expect(try read(#"{"flips": "是", "smooths": 3, "speed": "快", "duration": null, "excluded": [{"path": "/a"}], "isPaused": true, "crashes": "两次"}"#) == .with { $0.isPaused = true })
        let low = try read(#"{"speed": 0.1, "duration": 0, "crashes": -4}"#), high = try read(#"{"speed": 99, "duration": 5}"#)
        #expect(low.speed == 0.5 && low.duration == 0.15 && low.crashes == 0 && high.speed == 4 && high.duration == 0.8)
        #expect(MouseScrollSettings().speed == 1.5 && MouseScrollSettings().duration == 0.4)
    }
    @Test func 存了再读一样() throws {
        let settings = MouseScrollSettings.with {
            $0.flips = true; $0.smooths = true; $0.speed = 2.2; $0.duration = 0.3; $0.isPaused = true; $0.wasAsked = true; $0.crashes = 1
            $0.excluded = [ExcludedApp(bundleID: "a", path: nil, name: "甲"), ExcludedApp(bundleID: nil, path: "/b", name: "乙")]
        }
        #expect(try JSONDecoder().decode(MouseScrollSettings.self, from: JSONEncoder().encode(settings)) == settings)
    }
}
