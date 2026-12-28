import Contracts
import Foundation
@testable import MouseScroll
import ScrollEvents
import Testing
import ToolkitTestSupport

@MainActor @Suite struct 开始与暂停 {
    @Test func 默认关着_没有实例_没开过会话() throws {
        let desk = try Desk(nil, isOn: false)
        #expect(!MouseScrollComponent.manifest.enabledByDefault && desk.component == nil && desk.scroll.begins == 0 && !desk.isListed)
    }
    @Test func 五样都不写必需权限_暂停在按钮上叫暂停() {
        let actions = MouseScrollComponent.manifest.actions
        #expect(actions.allSatisfy(\.permissions.isEmpty) && MouseScrollComponent.manifest.permissions.keys.map(\.self) == [.accessibility])
        let toggle = actions[0]
        #expect(toggle.isToggle && toggle.entryTitles[.settings] == "暂停" && toggle.suggestedKey == nil && toggle.entries == [.menu, .search, .hotkey, .settings])
        #expect(actions.dropFirst(2).allSatisfy { $0.entries == [.settings] } && actions.map(\.title) == ["调整鼠标滚动", "鼠标滚动", "重新开始", "打开系统设置", "继续"])
    }
    @Test func 开着就有一个会话_反转两个轴() async throws {
        let desk = try Desk()
        try await desk.start()
        #expect(desk.scroll.begins == 1 && desk.isListed && desk.isTicked && desk.bench.permissions.asked.isEmpty)
        #expect(desk.scroll.session?.decide(sample()) == ScrollDecision(flip: [.vertical, .horizontal]))
        try await desk.sync()
        #expect(desk.scroll.begins == 1 && desk.scroll.session?.updates == 0)   // 没变就不动它
    }
    @Test func 点一下暂停_再点恢复_反转方向没变() async throws {
        let desk = try Desk()
        try await desk.start()
        try await desk.toggle()
        #expect(desk.scroll.session?.isGone == true && !desk.isTicked && desk.isListed && desk.component?.activities.isEmpty == true)
        #expect(desk.saved == .with { $0.flips = true; $0.isPaused = true })
        await desk.settle()
        #expect(desk.scroll.begins == 1 && desk.bench.ledger.entries().isEmpty)
        try await desk.toggle()
        #expect(await eventually { desk.state == .running })
        #expect(desk.scroll.begins == 2 && desk.isTicked && desk.saved == .flipping && desk.bench.permissions.asked.isEmpty)
    }
    @Test func 暂停着重新打开_仍然暂停() async throws {
        let desk = try Desk(.with { $0.flips = true; $0.isPaused = true })
        try await desk.sync()
        await desk.settle()
        #expect(desk.scroll.begins == 0 && desk.component?.activities.isEmpty == true && desk.isListed)
    }
    @Test func 开着平滑时换规则_连带清余量_反转照旧() async throws {
        let desk = try Desk(), context = desk.bench.settingsContext(for: Desk.id), model = MouseScrollSettingsModel(context: context)
        defer { context.close() }
        try await desk.start()
        model.update { $0.smooths = true }
        #expect(await eventually { desk.scroll.session?.decide(sample()) == ScrollDecision(flip: [.vertical, .horizontal], animate: true) })
        #expect(desk.scroll.session?.policy.glide is ScrollCurve && desk.scroll.session?.clears == 1 && desk.scroll.begins == 1)
        model.update { $0.speed = 3 }
        #expect(await eventually { desk.scroll.session?.clears == 2 })
        model.update { $0.smooths = false }
        #expect(await eventually { desk.scroll.session?.decide(sample()) == ScrollDecision(flip: [.vertical, .horizontal]) })
        // 平滑关着时，速度变了不用换规则。
        model.update { $0.speed = 2 }
        await desk.settle()
        #expect(desk.scroll.session?.clears == 3)
    }

    // MARK: 长截图

    @Test func 长截图时只反转_余量清掉_结束后恢复() async throws {
        let desk = try Desk(.both)
        try await desk.start()
        #expect(desk.scroll.session?.decide(sample()).animate == true && desk.scroll.session?.clears == 0)
        desk.isCapturing = true
        #expect(desk.scroll.session?.decide(sample()) == ScrollDecision(flip: [.vertical, .horizontal]) && desk.scroll.session?.clears == 1)
        #expect(desk.component?.activities.map(\.state) == [.deferred(.longCapture)] && desk.isTicked)
        desk.bench.router.changes.send()      // 没变就不动
        #expect(desk.scroll.session?.clears == 1)
        desk.isCapturing = false
        #expect(desk.scroll.session?.decide(sample()).animate == true && desk.component?.activities.map(\.state) == [.listening] && desk.scroll.begins == 1)
    }
    @Test func 没开平滑时长截图不动它_也不写原因() async throws {
        let desk = try Desk()
        try await desk.start()
        desk.isCapturing = true
        #expect(desk.scroll.session?.updates == 0 && desk.component?.activities.map(\.state) == [.listening])
        // 截着的时候打开平滑：先不平滑。
        try desk.save(.both)
        try await desk.sync()
        #expect(desk.scroll.session?.decide(sample()).animate == false && desk.component?.activities.map(\.state) == [.deferred(.longCapture)])
        desk.isCapturing = false
        #expect(desk.scroll.session?.decide(sample()).animate == true)
    }
    @Test func 长截图中暂停再继续_仍不平滑() async throws {
        let desk = try Desk(.both)
        try await desk.start()
        desk.isCapturing = true
        try await desk.toggle()
        #expect(desk.component?.activities.isEmpty == true)
        try await desk.toggle()
        #expect(await eventually { desk.state == .running })
        #expect(desk.scroll.session?.decide(sample()) == ScrollDecision(flip: [.vertical, .horizontal]) && desk.component?.activities.map(\.state) == [.deferred(.longCapture)])
        // 暂停着的时候截完，再继续就照常平滑。
        try await desk.toggle()
        desk.isCapturing = false
        try await desk.toggle()
        #expect(await eventually { desk.state == .running } && desk.scroll.session?.decide(sample()).animate == true)
    }

    // MARK: 授权

    @Test func 没授权时不开也不请求_菜单那一行还在() async throws {
        let desk = try Desk(granted: false)
        try await desk.sync()
        #expect(desk.scroll.begins == 0 && desk.bench.permissions.asked.isEmpty && desk.state == .needsPermission)
        #expect(desk.isListed && !desk.isTicked && desk.component?.activities.isEmpty == true)
        // 授权以后自己开始。
        desk.bench.permissions.granted = [.accessibility]; desk.fakes.permissions.changes.send()
        #expect(await eventually { desk.state == .running } && desk.scroll.begins == 1)
    }
    /// 服务还没发现、菜单里还打着勾的那一会儿。
    @Test func 开着时授权被撤_点一下能暂停_没有请求() async throws {
        let desk = try Desk()
        try await desk.start()
        desk.bench.permissions.granted = []
        #expect(desk.isTicked)
        try await desk.toggle()
        #expect(desk.saved.isPaused && desk.scroll.session?.isGone == true && desk.bench.permissions.asked.isEmpty && desk.bench.failures.isEmpty)
    }
    @Test func 停着又没授权_点一下只请求一次() async throws {
        let desk = try Desk(.with { $0.flips = true; $0.isPaused = true }, granted: false)
        try await desk.sync()
        // 没给：按取消结束，宿主不会再弹一次；已经不是暂停，之后给了就会开始。
        await #expect(throws: ActionError.cancelled) { try await desk.toggle() }
        #expect(desk.bench.permissions.asked == [.accessibility] && desk.scroll.begins == 0 && !desk.saved.isPaused && desk.isListed)
        desk.bench.permissions.onRequest = { _ in true }
        try await desk.toggle()
        #expect(await eventually { desk.state == .running })
        #expect(desk.bench.permissions.asked.count == 2 && desk.scroll.begins == 1)   // 请求答完的通知也会对齐，不能开两次
    }
    @Test func 服务说没授权_与正在处理时撤销_都停下() async throws {
        let desk = try Desk()
        try await desk.start()
        desk.bench.permissions.granted = []
        desk.scroll.session?.report(.needsPermission)
        #expect(desk.state == .needsPermission && !desk.isTicked && desk.component?.activities.isEmpty == true)
        desk.fakes.permissions.changes.send()
        #expect(desk.scroll.session?.isCancelled == true && desk.state == .needsPermission)
        desk.bench.permissions.granted = [.accessibility]; desk.fakes.permissions.changes.send()
        #expect(await eventually { desk.state == .running } && desk.scroll.begins == 2)
    }

    // MARK: 授权答复来得晚

    /// 代替那几次等待：由用例来放行，记着每次说要等多久。
    @MainActor private final class Naps {
        private(set) var asked: [Duration] = []
        private var gates: [Gate] = []
        func nap(_ time: Duration) async {
            let gate = Gate()
            asked.append(time); gates.append(gate)
            await gate.wait()
        }
        /// 到点了，等它看完。
        func pass() async { gates.forEach { $0.open() }; for _ in 0..<50 { await Task.yield() } }
    }
    private func waiting(_ settings: MouseScrollSettings = .flipping) async throws -> (desk: Desk, naps: Naps) {
        let desk = try Desk(settings, granted: false), naps = Naps()
        try await desk.sync()
        try #require(desk.component).wait = { await naps.nap($0) }
        await desk.settle()
        #expect(naps.asked.isEmpty && desk.bench.ledger.entries().isEmpty)      // 没收到变化就不去看
        desk.fakes.permissions.changes.send()
        await desk.settle()
        #expect(naps.asked == [.seconds(1)] && desk.state == .needsPermission && desk.bench.ledger.entries().map(\.holders.first?.component) == [Desk.id])
        return (desk, naps)
    }
    /// 第 1、3、6 秒各看一次，写成与前一次隔 1、2、3 秒。
    @Test(arguments: 1...4) func 授权变了却仍答没授权_再看三次_第几次给了就在第几次开始(_ round: Int) async throws {
        let (desk, naps) = try await waiting()
        for look in 1...3 {
            #expect(desk.scroll.begins == 0 && naps.asked == (1...look).map { Duration.seconds($0) })
            if look == round { desk.bench.permissions.granted = [.accessibility] }
            #expect(desk.scroll.begins == 0)
            await naps.pass()
            if look == round { break }
        }
        if round <= 3 {
            #expect(await eventually { desk.state == .running } && desk.scroll.begins == 1 && desk.isTicked)
        } else {
            // 三次看完就停：之后给了也要等下一次变化。
            desk.bench.permissions.granted = [.accessibility]
            await naps.pass()
            #expect(desk.scroll.begins == 0 && desk.state == .needsPermission && desk.bench.ledger.entries().isEmpty)
        }
        #expect(naps.asked.count == min(round, 3) && desk.bench.permissions.asked.isEmpty)
        try await desk.bench.runtime.disable([Desk.id])
        #expect(desk.bench.ledger.entries().isEmpty)
    }
    @Test func 又收到变化就重新数() async throws {
        let (desk, naps) = try await waiting()
        await naps.pass()
        desk.fakes.permissions.changes.send()
        await desk.settle()
        #expect(naps.asked == [.seconds(1), .seconds(2), .seconds(1)] && desk.bench.ledger.entries().count == 1)
        for _ in 0..<5 { await naps.pass() }                 // 旧的那几次不再接着看
        #expect(naps.asked == [.seconds(1), .seconds(2), .seconds(1), .seconds(2), .seconds(3)])
        #expect(desk.scroll.begins == 0 && desk.bench.ledger.entries().isEmpty && desk.bench.permissions.asked.isEmpty)
    }
    @Test(arguments: ["暂停", "两项都关", "关掉功能", "已经给了"]) func 中途就不再看(_ why: String) async throws {
        let (desk, naps) = try await waiting()
        switch why {
        case "暂停": try desk.save(.with { $0.flips = true; $0.isPaused = true }); try await desk.sync()
        case "两项都关": try desk.save(MouseScrollSettings()); try await desk.sync()
        case "关掉功能": try await desk.bench.runtime.disable([Desk.id])
        default: desk.bench.permissions.granted = [.accessibility]; desk.fakes.permissions.changes.send()
        }
        let isOn = why == "已经给了"
        if isOn { #expect(await eventually { desk.state == .running }) } else { #expect(desk.bench.ledger.entries().isEmpty) }   // 当场就放手，不等睡醒
        if !isOn { desk.bench.permissions.granted = [.accessibility] }
        await naps.pass()
        #expect(naps.asked == [.seconds(1)] && desk.scroll.begins == (isOn ? 1 : 0) && desk.bench.permissions.asked.isEmpty)
    }
    @Test func 暂停着或没事可做时_授权变了也不去看() async throws {
        for settings in [MouseScrollSettings.with { $0.flips = true; $0.isPaused = true }, MouseScrollSettings()] {
            let desk = try Desk(settings, granted: false), naps = Naps()
            try await desk.sync()
            try #require(desk.component).wait = { await naps.nap($0) }
            desk.fakes.permissions.changes.send()
            await desk.settle()
            #expect(naps.asked.isEmpty && desk.bench.ledger.entries().isEmpty)
        }
    }

    // MARK: 设置

    @Test func 反转关着时没有这一行_再打开就有() async throws {
        let desk = try Desk(MouseScrollSettings()), context = desk.bench.settingsContext(for: Desk.id), model = MouseScrollSettingsModel(context: context)
        defer { context.close() }
        try await desk.sync()
        #expect(!desk.isListed && desk.scroll.begins == 0 && desk.component?.activities.isEmpty == true)
        await #expect(throws: ActionError.self) { try await desk.toggle() }
        var changes = 0
        let watch = desk.bench.router.changes.observe { changes += 1 }
        model.update { $0.flips = true }
        #expect(await eventually { desk.state == .running })
        #expect(desk.isListed && changes > 0)
        model.update { $0.flips = false }
        #expect(await eventually { !desk.isListed && desk.scroll.session?.isGone == true })
        withExtendedLifetime(watch) {}
    }
    @Test func 改了排除的应用就换规则_不另开会话() async throws {
        let desk = try Desk()
        try await desk.start()
        try desk.save(.with { $0.flips = true; $0.excluded = [ExcludedApp(bundleID: "test.notes", path: nil, name: "备忘录")] })
        try await desk.sync()
        #expect(desk.scroll.begins == 1 && desk.scroll.session?.updates == 1 && desk.scroll.session?.decide(sample()) == ScrollDecision())
    }
    @Test func 设置存不进时照样停下_并说没存上() async throws {
        let desk = try Desk(), sealed = Sealed(desk.preferences)
        desk.bench.capabilities.register(.preferences) { _ in sealed }
        try await desk.start()
        sealed.isSealed = true
        await #expect(throws: ActionError.failed(.internalError, "设置没有保存成功")) { try await desk.toggle() }
        #expect(desk.scroll.session?.isGone == true && !desk.isTicked && !desk.saved.isPaused)
    }
}
/// 存不进去的偏好。
@MainActor final class Sealed: Preferences {
    private let real: any Preferences
    var isSealed = false
    init(_ real: any Preferences) { self.real = real }
    func load<V: Decodable>(_ type: V.Type, migrate: (Int, Data) throws -> V) throws(ActionError) -> V? { try real.load(type, migrate: migrate) }
    func save<V: Encodable>(_ value: V) throws(ActionError) { if isSealed { throw .failed(.file, "存不进") }; try real.save(value) }
}

/// 规格第 9 节活动表。
@MainActor @Suite struct 活动表 {
    typealias Row = (state: ScrollState, reason: String?, control: ActionID, isTicked: Bool)
    nonisolated static let rows: [Row] = [
        (.running, nil, MouseScrollComponent.toggle, true),
        (.starting, nil, MouseScrollComponent.toggle, true),
        (.refused(.blocked), "系统没有放行", MouseScrollComponent.openSettings, false),
        (.refused(.partial), "要对全部应用放行", MouseScrollComponent.openSettings, false),
        (.failed, "出错太多，已停止调整", MouseScrollComponent.restart, false),
    ]
    @Test(arguments: rows.indices) func 有活动的几行(_ index: Int) async throws {
        let row = Self.rows[index], desk = try Desk()
        try await desk.start()
        desk.scroll.session?.report(row.state)
        let activity = try #require(desk.component?.activities.first)
        #expect(desk.component?.activities.count == 1 && activity.title == "调整鼠标滚动" && activity.control == row.control && desk.isTicked == row.isTicked)
        #expect(activity.state == (row.reason.map { .attention($0) } ?? .listening))
        // 按钮上的字就是动作在设置入口的标题，见 `ActivitySnapshot`。
        let control = try #require(MouseScrollComponent.manifest.actions.first { $0.id == row.control }), button = control.entryTitles[.settings] ?? control.title
        #expect(button == (row.reason == nil ? "暂停" : row.control == MouseScrollComponent.restart ? "重新开始" : "打开系统设置"))
        #expect(desk.isListed)
    }
    /// 平滑停了：常驻那一条照旧，菜单仍打勾，另加一条。
    @Test(arguments: [ScrollState.Reason.clock, .mark, .slow, .post]) func 直通的四行(_ reason: ScrollState.Reason) async throws {
        let desk = try Desk(.both), isPost = reason == .post
        try await desk.start()
        desk.scroll.session?.report(.passthrough(reason))
        let activities = try #require(desk.component?.activities)
        #expect(activities.map(\.title) == ["调整鼠标滚动", "调整鼠标滚动"] && activities.map(\.control) == [MouseScrollComponent.toggle, isPost ? MouseScrollComponent.openSettings : MouseScrollComponent.restart])
        #expect(activities.map(\.state) == [.listening, .attention(isPost ? "平滑停了，系统没有放行" : "平滑停了，方向不受影响")] && desk.isTicked && Set(activities.map(\.id)).count == 2)
        // 自己好了就消失。
        desk.scroll.session?.report(.running)
        #expect(desk.component?.activities.map(\.state) == [.listening])
    }
    /// 服务要等下一格想平滑的滚动才收回直通，平滑关掉以后就一直留着。
    @Test func 平滑关掉以后不再说平滑停了() async throws {
        let desk = try Desk(.both)
        try await desk.start()
        desk.scroll.session?.report(.passthrough(.clock))
        var changes = 0
        let watch = desk.bench.router.changes.observe { changes += 1 }
        try desk.save(.flipping)
        try await desk.sync()
        #expect(desk.component?.activities.map(\.state) == [.listening] && desk.component?.trouble == nil && desk.isTicked && changes > 0)
        withExtendedLifetime(watch) {}
    }
    @Test func 平滑停了点重新开始_另开一次() async throws {
        let desk = try Desk(.both)
        try await desk.start()
        desk.scroll.session?.report(.passthrough(.slow))
        try await desk.perform(MouseScrollComponent.restart)
        #expect(await eventually { desk.state == .running } && desk.scroll.begins == 2 && desk.component?.activities.count == 1)
    }
    @Test func 没有活动的三行() async throws {
        let states: [(MouseScrollSettings, granted: Bool, isListed: Bool)] = [(.flipping, false, true), (.with { $0.flips = true; $0.isPaused = true }, true, true), (MouseScrollSettings(), true, false)]
        for (settings, granted, isListed) in states {
            let desk = try Desk(settings, granted: granted)
            try await desk.sync()
            #expect(desk.component?.activities.isEmpty == true && !desk.isTicked && desk.isListed == isListed)
        }
    }

    /// 没有开始处理，所以不靠服务报的状态。「没在说」与「在说」只差 `ScrollState`，由服务决定，见上面几条。
    @Test func 连续两次没有正常退出的一行() async throws {
        let desk = try Desk(.with { $0.smooths = true; $0.crashes = 2 })
        try await desk.sync()
        let activity = try #require(desk.component?.activities.first), action = try #require(MouseScrollComponent.manifest.actions.first { $0.id == activity.control })
        #expect(desk.component?.activities.count == 1 && activity.title == "调整鼠标滚动" && activity.state == .attention("连续两次没有正常退出，先不调整滚动"))
        #expect(action.id == "mouse.scroll.continue" && (action.entryTitles[.settings] ?? action.title) == "继续" && action.entries == [.settings])
        #expect(!desk.isTicked && desk.isListed && desk.scroll.begins == 0)
    }

    // MARK: 出错以后

    @Test func 用不了时回到前台各试一次_那一会儿文字不变_放行了就好() async throws {
        let desk = try Desk()
        desk.scroll.opening = [.starting, .refused(.partial)]
        try await desk.sync()
        #expect(await eventually { desk.state == .refused(.partial) })
        var seen: Set<String> = []
        let watch = desk.bench.router.changes.observe { seen.insert("\(desk.component?.activities.map(\.state) ?? [])") }
        desk.fakes.permissions.changes.send()   // 宿主的答复一直是真，不看它变没变
        #expect(await eventually { desk.scroll.begins == 2 })
        await desk.settle()
        #expect(desk.state == .refused(.partial) && seen.isEmpty && desk.scroll.begins == 2)
        desk.scroll.opening = [.starting, .running]
        desk.fakes.permissions.changes.send()
        #expect(await eventually { desk.state == .running } && desk.scroll.begins == 3 && desk.isTicked && desk.bench.permissions.asked.isEmpty)
        withExtendedLifetime(watch) {}
    }
    @Test func 出错太多停下后不自己再开_点重新开始才开() async throws {
        let desk = try Desk()
        try await desk.start()
        desk.scroll.session?.report(.failed)
        desk.fakes.permissions.changes.send(); try await desk.sync()
        await desk.settle()
        #expect(desk.scroll.begins == 1 && desk.state == .failed)
        try await desk.perform(MouseScrollComponent.restart)
        #expect(await eventually { desk.state == .running } && desk.scroll.begins == 2)
        // 从菜单点也一样。
        desk.scroll.session?.report(.failed)
        try await desk.toggle()
        #expect(await eventually { desk.state == .running } && desk.scroll.begins == 3)
    }
    @Test func 没开成时也不自己再试_点重新开始才开() async throws {
        let desk = try Desk(), other = try desk.scroll.begin(ScrollRules(.flipping).policy, for: desk.bench.ledger.host) { _ in }
        try await desk.sync()
        #expect(desk.component?.trouble == .failed)
        other.cancel()
        desk.fakes.permissions.changes.send(); try await desk.sync()
        await desk.settle()
        #expect(desk.scroll.begins == 1 && desk.state == .failed)
        try await desk.perform(MouseScrollComponent.restart)
        #expect(await eventually { desk.state == .running } && desk.scroll.begins == 2)
    }
    @Test func 旧的收不了尾时重新开始要照实说_收完再点就好() async throws {
        let desk = try Desk()
        try await desk.start()
        desk.scroll.finishes = false
        desk.scroll.session?.report(.failed)
        await #expect(throws: ActionError.failed(.internalError, "上一次的处理还没停下，稍后再试")) { try await desk.perform(MouseScrollComponent.restart) }
        #expect(desk.scroll.begins == 1 && desk.state == .failed && desk.component?.trouble == .failed)
        desk.scroll.finishes = true
        try await desk.perform(MouseScrollComponent.restart)
        #expect(await eventually { desk.state == .running } && desk.scroll.begins == 2)
    }
    @Test func 打开系统设置真的打开_不请求授权() async throws {
        let desk = try Desk()
        try await desk.start()
        desk.scroll.session?.report(.refused(.blocked))
        try await desk.perform(MouseScrollComponent.openSettings)
        #expect(desk.opened == 1 && desk.bench.permissions.asked.isEmpty)
    }
}

@MainActor @Suite struct 关掉 {
    @Test func 正在处理时关掉_账本为空_再开照旧() async throws {
        let desk = try Desk()
        for round in 1...10 {
            try await desk.start()
            #expect(desk.scroll.begins == round && !desk.bench.ledger.entries().isEmpty)
            try await desk.bench.runtime.disable([Desk.id])
            #expect(desk.scroll.session?.isGone == true && desk.bench.ledger.entries().isEmpty && desk.component == nil, "\(round)")
            try desk.bench.runtime.enable([Desk.id])
        }
        #expect(desk.saved == .flipping)
    }
    @Test func 关掉以后授权变了也不再开() async throws {
        let desk = try Desk()
        try await desk.start()
        try await desk.bench.runtime.disable([Desk.id])
        desk.fakes.permissions.changes.send()
        await desk.settle()
        #expect(desk.scroll.begins == 1)
    }
    @Test func 收不了尾时抛释放失败_同一个实例可以再收一次() async throws {
        let desk = try Desk()
        try await desk.start()
        let component = try #require(desk.component)
        desk.scroll.finishes = false
        await #expect(throws: ActionError.failed(.release, "滚动处理还没停下")) { try await component.shutdown() }
        #expect(desk.scroll.session?.isCancelled == true && !desk.bench.ledger.entries().isEmpty)
        desk.scroll.finishes = true
        try await component.shutdown()
        #expect(desk.bench.ledger.entries().isEmpty && component.activities.isEmpty)
        try await component.shutdown()   // 再叫一次也没事
    }
}
