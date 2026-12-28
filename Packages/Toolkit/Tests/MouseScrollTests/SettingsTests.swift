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
                                "出错太多，已停止调整", "已暂停", "反转和平滑都关着，滚轮保持原样", "平滑停了，方向不受影响", "平滑停了，系统没有放行"]
    private func lines(_ view: Offscreen) -> [String] { Self.lines.filter { has($0, view) } }

    @Test func 正常时只有开关与快捷键两张卡() async throws {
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
    @Test(arguments: [ScrollState.running, .refused(.partial), .off]) func 换主题(_ state: ScrollState) async throws {
        let desk = try Desk(state == .off ? .with { $0.flips = true; $0.isPaused = true } : .flipping)
        try await desk.sync()
        await desk.settle()
        if state != .off { desk.scroll.session?.report(state) }
        let context = desk.bench.settingsContext(for: Desk.id); defer { context.close() }
        #expect(await themeFaults("鼠标") { Offscreen.host(MouseScrollSettingsView(context: context).frame(maxHeight: .infinity, alignment: .top), width: 588, height: 300).window } == [])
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
