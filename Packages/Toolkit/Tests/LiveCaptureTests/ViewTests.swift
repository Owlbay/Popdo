import AppKit
import Contracts
@testable import LiveCapture
import Look
import Testing
import ToolkitTestSupport

/// 取景层整个放进不显示的窗口里：看有什么、放在哪、按键到不到。
@MainActor @Suite struct 取景层 {
    let studio = Studio()
    private let video: [LiveBarItem] = [.segment(label: "输出", options: [.init(id: "video", title: "视频"), .init(id: "gif", title: "动图")], selected: "video"), .button(id: "open", title: "打开视频…", symbol: "film")]
    private var region: ScreenTarget { .region(CGRect(x: 400, y: 320, width: 1200, height: 720), on: studio.screens[0].display) }
    init() {
        studio.screens = [Studio.screen(name: "内建显示器", width: 2400, height: 1440), Studio.screen(2, name: "外接", width: 2400, height: 1440, x: 1200)]
        studio.windows = [Studio.window(7, CGRect(x: 640, y: 240, width: 1240, height: 760))]
        studio.permissions.granted.insert(.microphone)
    }
    private func open(_ plan: LivePlan) async throws -> (view: FramingView, off: Offscreen, result: Task<Result<LiveOutcome, ActionError>, Never>) {
        let result = studio.waiting(try await studio.prepare(plan)), view = FramingView(studio.framing, screen: 0)
        return (view, Offscreen.host(view, width: 1200, height: 720), result)
    }
    private func names(_ view: NSView, _ off: Offscreen) -> [String] {
        view.layoutSubtreeIfNeeded()
        return off.elements.filter { $0.role == .button || $0.role == .popUpButton }.compactMap(\.label)
    }
    /// 旁白的框比按钮四周各多一点，量尺寸直接看视图。
    private func frame(_ id: String, in view: FramingView) -> CGRect? {
        func find(_ at: NSView) -> NSView? { at.identifier?.rawValue == id ? at : at.subviews.lazy.compactMap(find).first }
        return find(view).map { $0.convert($0.bounds, to: view) }
    }
    /// 条上有悬停提示的按钮。
    private func hints(_ view: NSView) -> [String] { ((view as? PrepButton)?.toolTip.map { [$0] } ?? []) + view.subviews.flatMap(hints) }
    private func press(_ key: UInt16, _ off: Offscreen, _ modifiers: NSEvent.ModifierFlags = []) {
        off.window.sendEvent(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 0, windowNumber: off.window.windowNumber, context: nil,
                                              characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: key)!)
    }

    @Test func 准备条的次序_没有的一组不出现() async throws {
        let (view, off, _) = try await open(Studio.plan(target: region, countsDown: true, items: video))
        #expect(names(view, off) == ["视频", "动图", "全屏", "窗口", "区域", "系统声音：关", "麦克风：关", "倒计时：3 秒", "打开视频…", "取消", "开始"])
        #expect(hints(view) == ["全屏", "窗口", "区域", "系统声音：关", "麦克风：关"])   // 只有图标的才要，与旁白同名
        #expect(off.find("mode.region")?.value as? Int == 1 && off.find("mode.window")?.value as? Int == 0)
        off.find("system")?.press(); off.find("microphone")?.press()
        #expect(await eventually { studio.framing.microphone != nil })
        view.render()
        #expect(names(view, off)[5...6] == ["系统声音：全部应用", "麦克风：内建麦克风"])
        #expect(hints(view) == ["全屏", "窗口", "区域"])
        // 按钮照画板的高度，条高 44。
        #expect(frame("start", in: view)?.height == 32 && frame("system", in: view)?.height == 32)

        let long = 取景层()
        let (plain, bare, _) = try await long.open(Studio.plan("长截图", target: region, audio: [], modes: [.region]))
        #expect(long.names(plain, bare) == ["取消", "开始"])
        let start = try #require(long.frame("start", in: plain))
        #expect(start.maxX == 800 - 6 && start.minY == 520 + 22 + 6)   // 靠范围右下
    }
    @Test func 菜单里打勾的是现在这个_末项是不录() async throws {
        _ = try await open(Studio.plan(countsDown: true))
        let framing = studio.framing
        framing.send(.defaultMicrophone)
        #expect(await eventually { framing.microphone != nil })
        func items(_ menu: NSMenu) -> [String] { menu.items.map { $0.isSeparatorItem ? "—" : ($0.state == .on ? "✓" : "") + $0.title } }
        #expect(items(PrepBar.microphoneMenu(framing)) == ["外接麦克风", "✓内建麦克风", "—", "不录麦克风"])
        #expect(items(PrepBar.systemMenu(framing)) == ["✓全部应用", "—", "不录系统声音"])
        #expect(items(PrepBar.countdownMenu(framing)) == ["关", "✓3 秒", "5 秒", "10 秒"])
        let menu = PrepBar.microphoneMenu(framing)
        menu.performActionForItem(at: 3)
        #expect(framing.microphone == nil && studio.microphoneUser == nil)
    }
    @Test func 牌子_区域写尺寸与提醒_窗口写名称_全屏写屏幕() async throws {
        let (view, off, _) = try await open(Studio.plan(target: region))
        func words() -> [String] { view.render(); view.layoutSubtreeIfNeeded(); return view.subviews.compactMap { $0 as? LiveBadge }.filter { !$0.isHidden }.map(\.words.spoken) }
        #expect(words() == ["1200 × 720", "通知和新窗口也会录进去"])
        studio.framing.choose(.window)
        #expect(words() == ["点按窗口"])
        studio.framing.pick()
        #expect(words() == ["终端，1240 × 760"])
        studio.framing.choose(.display)
        #expect(words() == ["内建显示器，2400 × 1440", "通知和新窗口也会录进去"])
        #expect(off.elements.contains { $0.role == .popUpButton && $0.label == "屏幕：内建显示器" })
    }
    /// 换了语言条会变宽，也要整个留在屏幕里：英文另用 `POPDO_LANGUAGE=en` 跑一遍。
    @Test func 范围很窄又贴边_条与牌子不出屏幕() async throws {
        studio.screens = [Studio.screen(name: "内建显示器", width: 2048, height: 1280)]
        for x in [4, 1980] {
            let (view, off, result) = try await open(Studio.plan(target: .region(CGRect(x: x, y: 320, width: 60, height: 500), on: studio.screens[0].display), countsDown: true, items: video))
            off.layOut(width: 1024, height: 640)
            studio.framing.system = true; studio.framing.send(.defaultMicrophone)
            #expect(await eventually { studio.framing.microphone != nil })
            view.render(); view.layoutSubtreeIfNeeded()
            let shown = view.subviews.filter { !$0.isHidden && ($0 is PrepBar || $0 is LiveBadge) }
            #expect(shown.count == 3 && shown.allSatisfy { view.bounds.contains($0.frame) }, "\(shown.map(\.frame))")
            studio.framing.send(.cancel)
            #expect(await result.value.failure == .cancelled)
        }
    }
    @Test func 应用与麦克风名称很长_截短名称_开始留在屏幕里() async throws {
        let app = "Adobe Premiere Pro 2026 (Beta)", device = "Logitech BRIO Ultra HD Webcam Microphone (USB Audio)"
        studio.screens = [Studio.screen(name: "内建显示器", width: 2048, height: 1280)]
        studio.windows = [Studio.window(7, CGRect(x: 640, y: 240, width: 1000, height: 700), app: app)]
        studio.devices = [.init(id: "mic", name: device)]
        let (view, off, _) = try await open(Studio.plan(target: .window(studio.windows[0].window), countsDown: true, items: video))
        off.layOut(width: 1024, height: 640)
        studio.framing.system = true; studio.framing.send(.defaultMicrophone)
        #expect(await eventually { studio.framing.microphone != nil })
        view.render(); view.layoutSubtreeIfNeeded()
        let bar = try #require(view.subviews.first { $0 is PrepBar }), start = try #require(frame("start", in: view))
        #expect(view.bounds.insetBy(dx: 10, dy: 0).contains(bar.frame) && bar.frame.contains(start), "\(bar.frame) \(start)")
        #expect(hints(view).contains { $0.contains(device) })   // 截掉的在悬停提示里看得到
        // 屏幕宽了就写全。
        off.layOut(width: 1600, height: 640)
        #expect(!hints(view).contains { $0.contains(device) || $0.contains(app) })
    }
    @Test func 只用键盘也能选_调_开始() async throws {
        let (view, off, result) = try await open(Studio.plan())
        off.window.makeFirstResponder(view)
        press(36, off)   // 还没选，不开始
        press(49, off)
        #expect(studio.framing.region == CGRect(x: 600, y: 360, width: 1200, height: 720) && studio.said == ["1200 × 720"])
        press(124, off, .shift); press(125, off, [.option, .shift]); press(126, off)
        #expect(studio.framing.region == CGRect(x: 610, y: 359, width: 1200, height: 730))
        view.render()
        press(48, off); press(48, off, .shift); press(48, off, .shift)   // 走一圈，回头是最后一个
        #expect((off.window.firstResponder as? NSView)?.identifier?.rawValue == "start")
        press(53, off)   // 焦点在按钮上，Esc 照样到得了
        #expect(await result.value.failure == .cancelled)
    }
    @Test func 鼠标框选时条让开_拖边与整体移动() async throws {
        let (view, _, _) = try await open(Studio.plan()), framing = studio.framing
        framing.pressed(CGPoint(x: 100, y: 100), on: 0)
        framing.dragged(CGPoint(x: 501, y: 301))
        view.render()
        #expect(framing.region == CGRect(x: 100, y: 100, width: 401, height: 201) && framing.size == "400 × 200" && view.subviews.contains { $0 is PrepBar && $0.isHidden })
        framing.released(); view.render()
        #expect(!view.subviews.contains { $0 is PrepBar && $0.isHidden })
        framing.pressed(CGPoint(x: 501, y: 200), on: 0); framing.dragged(CGPoint(x: 401, y: 0)); framing.released()
        #expect(framing.region == CGRect(x: 100, y: 100, width: 301, height: 201))
        framing.pressed(CGPoint(x: 200, y: 200), on: 0); framing.dragged(CGPoint(x: 210, y: 220)); framing.released()
        #expect(framing.region == CGRect(x: 110, y: 120, width: 301, height: 201))
        // 到另一块屏上重新框，原来的不留。
        framing.pressed(CGPoint(x: 10, y: 10), on: 1); framing.dragged(CGPoint(x: 110, y: 110)); framing.released()
        #expect(framing.chosen(on: 0) == nil && framing.active == 1 && framing.target == .region(CGRect(x: 10, y: 10, width: 100, height: 100), on: studio.screens[1].display))
    }
    @Test func 倒计时只剩胶囊_念出还有几秒() async throws {
        let (view, off, _) = try await open(Studio.plan(target: region, countsDown: true))
        studio.framing.send(.start)
        #expect(await eventually { studio.framing.stage != .choosing })
        view.render()
        #expect(names(view, off) == ["立即开始", "取消"] && off.elements.contains { $0.value as? String == "3 秒后录制" })
        let pill = try #require(view.subviews.first { $0 is CountPill }?.frame)
        #expect(pill.height == 56 && abs(pill.midX - 500) <= 1 && abs(pill.midY - 340) <= 1)
    }
    @Test func 窗口关了_先说清楚的一句() async throws {
        let (view, off, _) = try await open(Studio.plan(target: .window(studio.windows[0].window), note: "不含刚才的标注和遮挡"))
        #expect(names(view, off) == ["返回", "预览"])
        studio.framing.proceed()
        studio.windows = []
        studio.framing.refresh(); view.render()
        #expect(names(view, off) == ["重新选", "取消"])
    }
}
