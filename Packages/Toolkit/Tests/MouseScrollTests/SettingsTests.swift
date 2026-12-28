import AppKit
import Contracts
import Look
@testable import MouseScroll
import ScrollEvents
import SwiftUI
import Testing
import ToolkitTestSupport

@MainActor @Suite(.serialized) struct 鼠标设置区 {
    private func page(_ desk: Desk) -> (view: Offscreen, context: SettingsContext) {
        let context = desk.bench.settingsContext(for: Desk.id)
        return (Offscreen.host(MouseScrollSettingsView(context: context), width: 588), context)
    }
    private func has(_ text: String, _ view: Offscreen) -> Bool { view.words.contains(text) }
    /// 页顶那一行的各种文字。
    private static let lines = ["鼠标需要「\(Permission.accessibility.shortName)」权限", "系统没有放行，在系统设置里把 Popdo 关掉再打开", "要对全部应用放行，在系统设置里允许 Popdo 控制全部应用",
                                "出错太多，已停止调整", "已暂停", "反转和平滑都关着，滚轮保持原样", "平滑停了，方向不受影响", "平滑停了，系统没有放行", "连续两次没有正常退出，先不调整滚动"]
    private func lines(_ view: Offscreen) -> [String] { Self.lines.filter { has($0, view) } }

    @Test func 正常时页顶什么也没有() async throws {
        let desk = try Desk()
        try await desk.start()
        let (view, context) = page(desk); defer { context.close() }
        #expect(await eventually { has("反转方向", view) && has("触控板不变", view) && has("调整鼠标滚动", view) } && lines(view).isEmpty)
        view.find("mouse.flip")?.press()
        #expect(await eventually { !desk.saved.flips && desk.scroll.session?.isGone == true } && desk.bench.permissions.asked.isEmpty)
        #expect(await eventually { lines(view) == ["反转和平滑都关着，滚轮保持原样"] })
    }
    @Test func 平滑一行开关_开了就接过来_两项都关才说保持原样() async throws {
        let desk = try Desk()
        try await desk.start()
        let (view, context) = page(desk); defer { context.close() }
        #expect(await eventually { has("平滑", view) && view.find("mouse.smooth") != nil })
        view.find("mouse.smooth")?.press()
        #expect(await eventually { desk.saved == .both && desk.scroll.session?.decide(sample()).animate == true })
        view.find("mouse.flip")?.press()
        #expect(await eventually { desk.saved == .smoothing && desk.scroll.session?.decide(sample()) == ScrollDecision(animate: true) } && lines(view).isEmpty && desk.scroll.begins == 1)
    }
    @Test func 平滑停了的两种_按钮真的有用() async throws {
        let desk = try Desk(.both)
        try await desk.start()
        let (view, context) = page(desk); defer { context.close() }
        desk.scroll.session?.report(.passthrough(.post))
        #expect(await eventually { lines(view) == ["平滑停了，系统没有放行"] })
        view.find("mouse.remedy")?.press()
        #expect(await eventually { desk.opened == 1 } && desk.scroll.begins == 1)
        desk.scroll.session?.report(.passthrough(.clock))
        #expect(await eventually { lines(view) == ["平滑停了，方向不受影响"] })
        view.find("mouse.remedy")?.press()
        #expect(await eventually { desk.state == .running && lines(view).isEmpty } && desk.scroll.begins == 2)
    }
    @Test func 没授权又没问过时自己画_点去允许才请求() async throws {
        let desk = try Desk(granted: false)
        try await desk.sync()
        let (view, context) = page(desk); defer { context.close() }
        #expect(await eventually { lines(view) == [Self.lines[0]] })
        view.find("mouse.allow")?.press()
        #expect(await eventually { desk.bench.permissions.asked == [.accessibility] })
        // 问过了没给，由宿主在页头下面说，这里不再说一遍。
        #expect(await eventually { lines(view).isEmpty })
    }
    @Test func 用不了与出错的三种_按钮真的有用() async throws {
        let desk = try Desk()
        try await desk.start()
        let (view, context) = page(desk); defer { context.close() }
        for (index, state) in [ScrollState.refused(.blocked), .refused(.partial)].enumerated() {
            desk.scroll.session?.report(state)
            #expect(await eventually { lines(view) == [Self.lines[index + 1]] } && !has("去允许", view))
            view.find("mouse.remedy")?.press()
            #expect(await eventually { desk.opened == index + 1 })
        }
        desk.scroll.session?.report(.failed)
        #expect(await eventually { lines(view) == [Self.lines[3]] && has("重新开始", view) })
        view.find("mouse.remedy")?.press()
        #expect(await eventually { desk.state == .running && lines(view).isEmpty } && desk.scroll.begins == 2)
    }
    @Test func 重新开始不成时要说出来() async throws {
        let desk = try Desk()
        try await desk.start()
        desk.scroll.finishes = false; desk.scroll.session?.report(.failed)
        let (view, context) = page(desk); defer { context.close() }
        #expect(await eventually { view.find("mouse.remedy") != nil })
        view.find("mouse.remedy")?.press()
        #expect(await eventually { desk.fakes.prompts.asked.map(\.title) == ["上一次的处理还没停下，稍后再试"] })
    }
    @Test func 暂停时点继续() async throws {
        let desk = try Desk(.with { $0.flips = true; $0.isPaused = true })
        try await desk.sync()
        let (view, context) = page(desk); defer { context.close() }
        #expect(await eventually { lines(view) == ["已暂停"] })
        view.find("mouse.resume")?.press()
        #expect(await eventually { desk.state == .running && lines(view).isEmpty } && !desk.saved.isPaused)
    }
    /// 几样同时有时只说最上面的一样。功能关着时都不说，开关仍能改。
    @Test func 同时只有一行_功能关着时没有() async throws {
        let desk = try Desk(.with { $0.isPaused = true }, granted: false)
        let context = desk.bench.settingsContext(for: Desk.id); defer { context.close() }
        #expect(MouseScrollSettingsModel(context: context).notice == .permission)
        desk.bench.permissions.granted = [.accessibility]
        #expect(MouseScrollSettingsModel(context: context).notice == .paused)
        try desk.save(MouseScrollSettings())
        #expect(MouseScrollSettingsModel(context: context).notice == .idle)
        try await desk.bench.runtime.disable([Desk.id])
        let model = MouseScrollSettingsModel(context: context)
        #expect(model.notice == nil)
        model.update { $0.flips = true }
        await desk.settle()
        #expect(desk.saved.flips && desk.component == nil && desk.scroll.begins == 0 && desk.fakes.prompts.asked.isEmpty)
    }
    @Test func 连续两次没有正常退出_点继续就开始() async throws {
        let desk = try Desk(.with { $0.flips = true; $0.crashes = 2 })
        try await desk.sync()
        let (view, context) = page(desk); defer { context.close() }
        #expect(await eventually { lines(view) == ["连续两次没有正常退出，先不调整滚动"] && has("继续", view) })
        view.find("mouse.remedy")?.press()
        #expect(await eventually { desk.state == .running && lines(view).isEmpty } && desk.scroll.begins == 1)
    }

    // MARK: 同类工具

    private static let one = "「甲工具」可能也在改滚动。方向或手感不对时，先关掉其中一个。", two = "「甲工具」等 2 个应用可能也在改滚动。方向或手感不对时，先关掉其中一个。"

    @Test func 有同类时单独一条_与已暂停两条都在() async throws {
        let desk = try Desk(.with { $0.flips = true; $0.isPaused = true })
        try await desk.sync()
        desk.scroll.others = ["甲工具", "乙工具"]
        let (view, context) = page(desk); defer { context.close() }
        #expect(await eventually { lines(view) == ["已暂停"] && has(Self.two, view) } && !has(Self.one, view))
        // 接在页顶那一行下面，开关上面。
        let words = view.words, places = ["已暂停", Self.two, "反转方向"].compactMap(words.firstIndex)
        #expect(places.count == 3 && places == places.sorted())
    }
    /// 页面打开时、又开始一次时、应用打开或退出时读；别的时候不读。
    @Test func 什么时候读同类() async throws {
        let desk = try Desk(), apps = Crowd()
        try await desk.start()
        let context = desk.bench.settingsContext(for: Desk.id); defer { context.close() }
        var model: MouseScrollSettingsModel? = MouseScrollSettingsModel(context: context, apps: apps.view)
        #expect(model?.rivals == nil && apps.watchers == 1)
        desk.scroll.others = ["甲工具"]
        desk.bench.router.changes.send(); model?.update { $0.speed = 2 }
        await desk.settle()
        #expect(model?.rivals == nil)            // 没有理由再读
        apps.change()
        #expect(model?.rivals == Self.one)
        desk.scroll.others = []
        apps.change()
        #expect(model?.rivals == nil)
        // 刚打开的应用晚一点才开始拦：过一会儿再读一次。
        desk.scroll.others = ["甲工具", "乙工具"]
        #expect(await eventually { model?.rivals == Self.two })
        desk.scroll.others = ["甲工具"]
        try await desk.toggle(); try await desk.toggle()
        #expect(await eventually { model?.rivals == Self.one } && desk.scroll.begins == 2)
        // 功能关着时不说。
        try await desk.bench.runtime.disable([Desk.id])
        #expect(await eventually { model?.rivals == nil })
        model = nil
        #expect(apps.watchers == 0)
    }

    // MARK: 滑块

    private func sliders(_ view: NSView) -> [DialSlider] { (view as? DialSlider).map { [$0] } ?? view.subviews.flatMap(sliders) }
    /// 像鼠标拖着那样，依次停在几个位置上。
    private func drag(_ slider: DialSlider, _ values: [Double], during: () -> Void = {}) {
        slider.track {
            for value in values { slider.doubleValue = value; slider.sendAction(slider.action, to: slider.target) }
            during()
        }
    }
    @Test func 拖动时边拖边生效_松手才写一次盘() async throws {
        let desk = try Desk(.smoothing)
        try await desk.start()
        let counting = Counting(desk.preferences), context = desk.bench.settingsContext(for: Desk.id, preferences: counting)
        defer { context.close() }
        let view = Offscreen.host(MouseScrollSettingsView(context: context), width: 588)
        try #require(await eventually { sliders(view.view).count == 2 })
        let speed = sliders(view.view)[0], clears = try #require(desk.scroll.session).clears
        drag(speed, [2, 2.5, 3]) {
            #expect(counting.saves == 0 && desk.saved.speed == 1.5 && desk.component?.settings.speed == 3)
            #expect(desk.scroll.session?.clears == clears + 3)   // 每挪一下都换了规则
        }
        #expect(counting.saves == 1 && desk.saved == .with { $0.smooths = true; $0.speed = 3 })
        await desk.settle()
        #expect(desk.component?.settings.speed == 3 && counting.saves == 1)
    }
    @Test func 默认位置附近吸过去_键盘每次一小步不吸() async throws {
        #expect(ScrollDial.speed.dragged(to: 1.59) == 1.5 && ScrollDial.speed.dragged(to: 1.7) == 1.7)
        #expect(ScrollDial.duration.dragged(to: 0.415) == 0.4 && ScrollDial.duration.dragged(to: 0.45) == 0.45)
        #expect(ScrollDial.speed.dragged(to: 99) == 4 && ScrollDial.duration.dragged(to: -1) == 0.15)
        #expect(ScrollDial.duration.stepped(0.41, by: -1) == 0.36 && ScrollDial.speed.stepped(1.45, by: 1) == 1.55 && ScrollDial.speed.stepped(4, by: 1) == 4)
        let desk = try Desk(.smoothing)
        let (view, context) = page(desk); defer { context.close() }
        try #require(await eventually { sliders(view.view).count == 2 })
        let speed = sliders(view.view)[0]
        let right = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                                                  characters: "\u{F703}", charactersIgnoringModifiers: "\u{F703}", isARepeat: false, keyCode: 124))
        speed.keyDown(with: right)
        #expect(await eventually { desk.saved.speed == 1.6 && speed.doubleValue == 1.6 })
        #expect(speed.cell?.accessibilityPerformDecrement() == true && desk.saved.speed == 1.5)
    }
    @Test func 旁白念名称与数值_平滑关着时拨不动() async throws {
        let desk = try Desk(.with { $0.smooths = true; $0.speed = 2.2; $0.duration = 0.3 })
        let (view, context) = page(desk); defer { context.close() }
        try #require(await eventually { sliders(view.view).count == 2 })
        let cells = sliders(view.view).compactMap(\.cell)
        #expect(cells.map { $0.accessibilityLabel() } == ["速度", "顺滑程度"])
        #expect(cells.map { $0.accessibilityValueDescription() } == ["2.2 倍", "0.3 秒"])
        #expect(sliders(view.view).allSatisfy { $0.isEnabled })
        view.find("mouse.smooth")?.press()
        #expect(await eventually { sliders(view.view).allSatisfy { !$0.isEnabled } })
    }

    // MARK: 不调整的应用

    @Test func 加进名单的当场原样放行_同一个只占一行_程序坞与自己加不了() async throws {
        let desk = try Desk(.both)
        try await desk.start()
        let context = desk.bench.settingsContext(for: Desk.id); defer { context.close() }
        let model = MouseScrollSettingsModel(context: context, apps: .fake)
        let clears = try #require(desk.scroll.session).clears
        model.exclude(URL(filePath: "/Applications/Notes.app"))
        #expect(await eventually { desk.scroll.session?.decide(sample()) == ScrollDecision() })
        #expect(desk.scroll.session?.clears == clears + 1)   // 正在走的余量当场清掉
        for name in ["Notes", "Dock", "Popdo", "Broken"] { model.exclude(URL(filePath: "/Applications/\(name).app")) }
        model.exclude(URL(filePath: "/Applications/tool.app")); model.exclude(URL(filePath: "/Applications/tool.app"))
        #expect(desk.saved.excluded == [ExcludedApp(bundleID: "test.notes", name: "Notes"), ExcludedApp(path: "/tool", name: "tool")])
        await desk.settle()
        #expect(desk.scroll.session?.decide(sample(ScrollTarget(pid: 9, path: "/tool", isKnown: true))) == ScrollDecision())
    }
    @Test func 删掉的应用那一行还在_减号能移除() async throws {
        let desk = try Desk(.with { $0.flips = true; $0.excluded = [ExcludedApp(bundleID: "test.gone", name: "旧应用"), ExcludedApp(bundleID: "test.notes", name: "旧名")] })
        let context = desk.bench.settingsContext(for: Desk.id); defer { context.close() }
        let view = Offscreen.host(MouseScrollSettingsView(context: context, apps: .fake), width: 588)
        // 装着的用现在的名称，删掉的用当时记下的。
        #expect(await eventually { view.labeled("移除「旧应用」") != nil && view.labeled("移除「Notes」") != nil && has("添加应用", view) })
        view.labeled("移除「旧应用」")?.press()
        #expect(await eventually { desk.saved.excluded.map(\.name) == ["旧名"] })
        view.labeled("移除「Notes」")?.press()
        #expect(await eventually { desk.saved.excluded.isEmpty && view.find("mouse.exclude.add") != nil && has("不调整的应用", view) })
    }
    @Test func 从菜单暂停_页顶给继续_两个开关不动() async throws {
        let desk = try Desk(.both)
        try await desk.start()
        let (view, context) = page(desk); defer { context.close() }
        try await desk.toggle()
        #expect(await eventually { lines(view) == ["已暂停"] && has("继续", view) })
        #expect(desk.saved.flips && desk.saved.smooths)
        view.find("mouse.resume")?.press()
        #expect(await eventually { desk.state == .running && lines(view).isEmpty })
        #expect(desk.saved == .both)
    }

    // MARK: 首次打开

    private func ask(_ desk: Desk) async -> Bool {
        let context = desk.bench.settingsContext(for: Desk.id); defer { context.close() }
        return await MouseScrollConsent.ask(context)
    }
    /// 文字与次序照画板 MouseAsk，先选中「只平滑」。
    @Test func 第一次打开先问一句() async throws {
        let desk = try Desk(nil, isOn: false)
        #expect(await !ask(desk))
        let question = try #require(desk.fakes.prompts.asked.first)
        #expect(question.title == "想让鼠标滚轮怎么变？" && question.detail == "触控板不受影响，之后可以在设置里改。" && question.icon == nil && question.rows.isEmpty)
        #expect(question.choice?.options.map(\.title) == ["只平滑", "只反转方向", "平滑和反转"] && question.choice?.selected == question.choice?.options.first?.id)
        #expect(question.buttons.map(\.title) == ["取消", "打开"] && question.buttons.last?.role == .primary)
    }
    @Test func 已有同类时_说明里多一句() async throws {
        let desk = try Desk(nil, isOn: false)
        desk.scroll.others = ["甲工具"]
        #expect(await !ask(desk))
        #expect(desk.fakes.prompts.asked.first?.detail == "触控板不受影响，之后可以在设置里改。\n\(Self.one)")
    }
    @Test(arguments: [("只平滑", MouseScrollSettings.smoothing), ("只反转方向", .flipping), ("平滑和反转", .both)]) func 选哪样就打开哪样_当场请求_没给也照开_只问一次(_ title: String, _ expected: MouseScrollSettings) async throws {
        let desk = try Desk(nil, granted: false, isOn: false)
        desk.fakes.prompts.answer = { question in Answer(button: "open", choice: question.choice?.options.first { $0.title == title }?.id) }
        #expect(await ask(desk))
        var expected = expected
        expected.wasAsked = true
        #expect(desk.saved == expected && desk.bench.permissions.asked == [.accessibility])
        #expect(await ask(desk) && desk.fakes.prompts.asked.count == 1 && desk.saved == expected)
    }
    @Test func 点取消不打开_没存_没请求_下次再问() async throws {
        let desk = try Desk(nil, granted: false, isOn: false)
        #expect(await !ask(desk))
        #expect(MouseScrollSettings.saved(in: desk.preferences) == nil && desk.bench.permissions.asked.isEmpty)
        #expect(await !ask(desk) && desk.fakes.prompts.asked.count == 2)
    }
    /// 只能反转那时存下的：开着反转，没问过。
    @Test func 以前只反转的人不问_保持只反转_记成问过() async throws {
        let desk = try Desk(.flipping, isOn: false)
        #expect(await ask(desk))
        #expect(desk.fakes.prompts.asked.isEmpty && desk.saved == .with { $0.flips = true; $0.wasAsked = true })
    }
    @Test func 问过的照上次的样子_不替他改() async throws {
        let off = MouseScrollSettings.with { $0.wasAsked = true }, desk = try Desk(off, isOn: false)
        #expect(await ask(desk))
        #expect(desk.saved == off && desk.bench.permissions.asked.isEmpty && desk.fakes.prompts.asked.isEmpty)
        // 两项都关、或暂停着，开了也不处理，不请求授权。
        desk.bench.permissions.granted = []
        #expect(await ask(desk))
        try desk.save(.with { $0.flips = true; $0.isPaused = true })
        #expect(await ask(desk))
        #expect(desk.bench.permissions.asked.isEmpty)
        try desk.save(.flipping)
        #expect(await ask(desk))
        #expect(desk.bench.permissions.asked == [.accessibility])
    }
}

/// 应用打开、退出由测试来报。
@MainActor private final class Crowd {
    private let signal = ChangeSignal()
    private(set) var watchers = 0
    func change() { signal.send() }
    var view: MouseScrollApps {
        var apps = MouseScrollApps.fake
        apps.settling = .milliseconds(20)
        apps.follow = { [unowned self] change in
            let watch = signal.observe(change)
            watchers += 1
            return Subscription { [weak self] in watch.cancel(); self?.watchers -= 1 }
        }
        return apps
    }
}
/// 数写了几次盘。
@MainActor private final class Counting: Preferences {
    private let inner: any Preferences
    private(set) var saves = 0
    init(_ inner: any Preferences) { self.inner = inner }
    func load<V: Decodable>(_ type: V.Type, migrate: (Int, Data) throws -> V) throws(ActionError) -> V? { try inner.load(type, migrate: migrate) }
    func save<V: Encodable>(_ value: V) throws(ActionError) { saves += 1; try inner.save(value) }
}
extension MouseScrollApps {
    /// 装着笔记、程序坞、本应用、一个没有标识的小工具；「Broken」认不出来，「test.gone」已经删了。
    static var fake: Self {
        Self(own: "local.popdo", identity: { url in
            switch url.deletingPathExtension().lastPathComponent {
            case "Notes": ExcludedApp(bundleID: "test.notes", name: "Notes")
            case "Dock": ExcludedApp(bundleID: "com.apple.dock", name: "Dock")
            case "Popdo": ExcludedApp(bundleID: "local.popdo", name: "Popdo")
            case "tool": ExcludedApp(path: "/tool", name: "tool")
            default: nil
            }
        }, installed: { $0.bundleID == "test.notes" ? ("Notes", NSImage()) : nil }, follow: { _ in Subscription {} })
    }
}
