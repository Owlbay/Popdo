@testable import ClipboardHistory
import Contracts
import Foundation
import Testing
import ToolkitTestSupport

private let unlimited = Policy(keep: nil, count: nil, megabytes: nil)

/// 重新同意之前先看库里有什么：有记录就沿用、不给选，没有才给选，打不开就不问。
@MainActor @Suite(.serialized, .timeLimit(.minutes(1))) struct 开启前先看库 {
    private let ask = "从现在起记录复制的内容？", notOpened = "历史打不开，再试一次"
    /// 重置过设置：同意没了，偏好是默认值，库还在。
    private func reset(_ stocks: [Stock], _ policy: Policy = unlimited, faults: StoreFaults = StoreFaults()) async throws -> Rig {
        let rig = try await Rig.stocked(stocks, policy, faults: faults)
        rig.fakes.vault.reset(Rig.id)
        return rig
    }
    private func policy(in rig: Rig) async throws -> Policy {
        let store = HistoryStore(folder: rig.folder), policy = try await store.open()
        await store.close()
        return policy
    }
    private func start(_ choice: String? = nil) -> (Question) -> Answer? { { $0.buttons.count == 2 ? Answer(button: "start", choice: choice ?? $0.choice?.selected) : nil } }
    /// 两个入口：设置开关（首次打开窗也走它），和快捷键、菜单走的 `open()`。返回答应了没有。
    private func consent(_ rig: Rig, by entry: String) async throws -> Bool {
        if entry == "开关" {
            let context = rig.bench.settingsContext(for: Rig.id)
            defer { context.close() }
            return await HistoryConsent.confirm(context)
        }
        let history = try rig.bench.instance(HistoryComponent.self) ?? rig.make()
        let opening = Task { do { _ = try await rig.bench.run("clipboard.history.open"); return true } catch { return false } }
        #expect(await eventually { rig.panel?.model.isLoaded == true })
        #expect(history.state == .recording)
        rig.panel?.close()
        let isAgreed = await opening.value
        await rig.settle()
        return isAgreed
    }

    // MARK: 三种情形

    @Test(arguments: ["开关", "菜单"]) func 有记录_写现有的策略与条数_不给选_同意后不变(entry: String) async throws {
        let rig = try await reset([Stock(count: 12480, daysAgo: 1100)])
        rig.fakes.prompts.answer = start("7")
        #expect(try await consent(rig, by: entry))
        let question = try #require(rig.fakes.prompts.asked.first)
        #expect(question.title == ask && question.choice == nil && question.rows[2].title == "保存" && question.rows[2].text == "不限时间，条数、容量不限，已有 12,480 条")
        #expect(rig.saved.policy == unlimited && rig.saved.consentedAt == rig.clock.now && rig.fakes.prompts.asked.count == 1)
        if entry == "菜单" { try await rig.bench.runtime.disable([Rig.id]) }
        #expect(try await policy(in: rig) == unlimited && rig.stored() == 12480)
    }
    @Test(arguments: ["开关", "菜单"]) func 没有记录_选了一年库里就是一年(entry: String) async throws {
        let rig = try await reset([], Policy(keep: 30, count: 1000, megabytes: 5120))
        rig.fakes.prompts.answer = start("365")
        #expect(try await consent(rig, by: entry))
        let question = try #require(rig.fakes.prompts.asked.first)
        #expect(question.choice?.selected == "30" && question.rows[2].text == "最多 1,000 条、5 GB")
        if entry == "菜单" { try await rig.bench.runtime.disable([Rig.id]) }
        #expect(rig.saved.policy == Policy(keep: 365, count: 1000, megabytes: 5120) && rig.saved.consentedAt != nil)
        #expect(try await policy(in: rig) == Policy(keep: 365, count: 1000, megabytes: 5120))
    }
    @Test func 选不限时间_与不改() async throws {
        for (choice, keep) in [("0", Int?.none), ("7", 7)] {
            let rig = try await reset([], Policy())
            rig.fakes.prompts.answer = start(choice)
            #expect(try await consent(rig, by: "开关"))
            #expect(try await policy(in: rig) == Policy(keep: keep) && rig.saved.policy == Policy(keep: keep))
        }
    }
    @Test(arguments: ["开关", "菜单"], [StoreError.full, .failed, .unreadable]) func 库打不开_不问不存_能打开后一条不少(entry: String, error: StoreError) async throws {
        let isBroken = Flag(), rig = try await reset([Stock(count: 3)], faults: StoreFaults(open: { () throws(StoreError) in if isBroken.isOn { throw error } }))
        rig.fakes.prompts.answer = start("7")
        let text = error == .unreadable ? "历史读不出来，可以在设置里清除后重新开始" : notOpened
        if entry == "开关" {
            #expect(try await !consent(rig, by: entry))
            #expect(rig.fakes.prompts.asked.map(\.title) == [text] && rig.fakes.prompts.asked[0].buttons.map(\.title) == ["关闭"])
        } else {
            _ = try rig.make()
            await #expect(throws: ActionError.failed(.file, text)) { try await rig.bench.run("clipboard.history.open") }
            #expect(rig.fakes.prompts.asked.isEmpty)
        }
        #expect(!rig.fakes.vault.hasSaved(Rig.id))
        isBroken.isOn = false
        #expect(try await consent(rig, by: entry))
        await rig.settle()
        #expect(try rig.stored() == 3 && rig.saved.policy == unlimited && rig.saved.consentedAt != nil)
    }
    /// 开关还开着就重置了设置，再从菜单打开，这条路最常走到。
    @Test func 开着时重置设置_再从菜单打开_沿用库里的() async throws {
        let rig = try await Rig.stocked([Stock(count: 128, daysAgo: 100)], Policy(keep: 365, count: 1000, megabytes: 500)); _ = try await rig.start(); await rig.settle()
        try await rig.bench.runtime.disable([Rig.id])
        rig.fakes.vault.reset(Rig.id)
        let history = try rig.make()
        #expect(history.state == .needsConsent)
        // 先取消一次：什么都没存，也没开始记。
        await #expect(throws: ActionError.cancelled) { try await rig.bench.run("clipboard.history.open") }
        #expect(history.state == .needsConsent && !rig.fakes.vault.hasSaved(Rig.id) && rig.clock.timers.isEmpty)
        rig.fakes.prompts.answer = start("7")
        #expect(try await consent(rig, by: "菜单"))
        #expect(rig.fakes.prompts.asked.allSatisfy { $0.choice == nil } && rig.fakes.prompts.asked.map { $0.rows[2].text } == Array(repeating: "1 年，最多 1,000 条、500 MB，已有 128 条", count: 2))
        try await rig.bench.runtime.disable([Rig.id])
        #expect(try await policy(in: rig) == Policy(keep: 365, count: 1000, megabytes: 500) && rig.stored() == 128)
    }

    // MARK: 文字

    @Test func 四种上限写法_有没有记录各一遍() {
        let limits: [(Int?, Int?, String)] = [(500, 200, "最多 500 条、200 MB"), (5000, nil, "最多 5,000 条，容量不限"), (nil, 1024, "最多 1 GB，条数不限"), (nil, nil, "条数、容量不限")]
        for (count, size, text) in limits {
            let empty = HistoryConsent.question(Policy(keep: 7, count: count, megabytes: size), count: 0)
            #expect(empty.rows[2].text == text && empty.choice?.selected == "7")
            #expect(empty.choice?.options.map(\.id) == ["1", "7", "30", "90", "365", "0"] && empty.choice?.options.map(\.title) == ["1 天", "7 天", "30 天", "90 天", "1 年", "不限时间"])
            let used = HistoryConsent.question(Policy(keep: 7, count: count, megabytes: size), count: 128)
            #expect(used.rows[2].text == "7 天，\(text)，已有 128 条" && used.choice == nil)
            #expect(used.rows.map(\.title) == empty.rows.map(\.title) && used.buttons.map(\.id) == ["cancel", "start"])
        }
    }
    @Test func 按类型的写法_没有记录时先选最短的() {
        var policy = unlimited; policy[.image] = 30; policy[.files] = 90
        #expect(HistoryConsent.question(policy, count: 12480).rows[2].text == "按类型，条数、容量不限，已有 12,480 条")
        #expect(HistoryConsent.question(policy, count: 0).choice?.selected == "30")
        #expect(HistoryConsent.question(unlimited, count: 0).choice?.selected == "0")
    }

    // MARK: 没答应、没存成，就什么都没变

    @Test(arguments: [0, 3]) func 取消_库与偏好都没动(count: Int) async throws {
        let rig = try await reset(count == 0 ? [] : [Stock(count: count)], Policy(keep: 30))
        #expect(try await !consent(rig, by: "开关"))
        #expect(rig.fakes.prompts.asked.map(\.title) == [ask] && !rig.fakes.vault.hasSaved(Rig.id) && rig.feed.board.withLock { $0.dataReads } == 0)
        #expect(try await policy(in: rig) == Policy(keep: 30) && rig.stored() == Int64(count))
    }
    /// 首次打开窗的预演：偏好存不下。库也不能改，答应过这件事要靠「走到了存」认出来。
    @Test func 偏好存不下_不写库() async throws {
        let rig = try await reset([], Policy(keep: 30)), sealed = Sealed(rig.preferences), folder = rig.folder
        let desk: (any Preferences) -> HistoryDesk = { HistoryDesk(live: nil, preferences: $0, folder: folder) }
        rig.fakes.prompts.answer = start("365")
        let prompts = rig.bench.settingsContext(for: Rig.id)
        #expect(try await !HistoryConsent.confirm(prompts.prompts, sealed, nil, desk) && sealed.saves == 1)
        #expect(try await policy(in: rig) == Policy(keep: 30))
        // 光是看库、取消，不能让预演以为答应了。
        rig.fakes.prompts.answer = { _ in nil }
        #expect(try await !HistoryConsent.confirm(prompts.prompts, sealed, nil, desk) && sealed.saves == 1)
        prompts.close()
    }
    @Test func 写库失败_说一句_没有存同意() async throws {
        let isFull = Flag(false), rig = try await reset([], Policy(keep: 30), faults: StoreFaults(open: { () throws(StoreError) in if isFull.isOn { throw .full } }))
        rig.fakes.prompts.answer = { [ask] in guard $0.title == ask else { return nil }; isFull.isOn = true; return Answer(button: "start", choice: "365") }
        #expect(try await !consent(rig, by: "开关"))
        #expect(rig.fakes.prompts.asked.map(\.title) == [ask, notOpened] && rig.saved.consentedAt == nil)
        isFull.isOn = false
        #expect(try await policy(in: rig) == Policy(keep: 30))
    }

    // MARK: 问着的时候

    @Test func 问着时停用_不写不存() async throws {
        let rig = try await reset([], Policy(keep: 30)), window = Gate(); _ = try rig.make()
        rig.fakes.prompts.window = window
        rig.fakes.prompts.answer = start("365")
        let opening = Task { try await rig.bench.run("clipboard.history.open") }
        #expect(await eventually { rig.fakes.prompts.asked.count == 1 })
        try await rig.bench.runtime.disable([Rig.id])
        window.open()
        await #expect(throws: ActionError.self) { try await opening.value }
        #expect(!rig.fakes.vault.hasSaved(Rig.id))
        #expect(try await policy(in: rig) == Policy(keep: 30))
    }
    /// 停用卡在半路，库还在它手里：答应了也不存，免得和它抢。
    @Test func 问着时停用没停干净_答应了也不存() async throws {
        let stop = Stop(), rig = try await Rig.stocked([Stock(count: 3)]), history = try await rig.start(), window = Gate(), context = rig.bench.settingsContext(for: Rig.id)
        await rig.settle()
        rig.fakes.vault.reset(Rig.id)
        rig.fakes.prompts.window = window
        rig.fakes.prompts.answer = start()
        let asking = Task { await HistoryConsent.confirm(context) }
        #expect(await eventually { rig.fakes.prompts.asked.count == 1 })
        let blocking = Task { try await history.use("挡住") { _ throws(StoreError) in stop.wait() } }
        #expect(await eventually { stop.hasArrived })
        let disabling = Task { try await rig.bench.runtime.disable([Rig.id]) }
        #expect(await eventually { !history.isActive })
        window.open()
        #expect(await !asking.value)
        #expect(!rig.fakes.vault.hasSaved(Rig.id) && rig.fakes.prompts.asked.map(\.title) == [ask, notOpened])
        stop.open()
        try await disabling.value
        _ = try? await blocking.value
        context.close()
    }
    /// 设置里和菜单里各开着一个：先答应的算数，后答的不能把它的策略改掉。
    @Test func 问着时别处已经同意并在记录_不改它的() async throws {
        let rig = try await reset([], Policy(keep: 30)), window = Gate(), context = rig.bench.settingsContext(for: Rig.id)
        rig.fakes.prompts.window = window
        rig.fakes.prompts.answer = start("1")
        let asking = Task { await HistoryConsent.confirm(context) }
        #expect(await eventually { rig.fakes.prompts.asked.count == 1 })
        rig.fakes.prompts.window = nil
        rig.fakes.prompts.answer = start("365")
        #expect(try await consent(rig, by: "菜单"))
        rig.clock.advance(60)
        rig.fakes.prompts.answer = start("1")
        window.open()
        #expect(await asking.value)
        await rig.settle()
        #expect(rig.saved.policy == Policy(keep: 365) && rig.saved.consentedAt == rig.clock.now - 60)
        #expect(rig.bench.instance(HistoryComponent.self)?.settings.policy == Policy(keep: 365))
        context.close()
    }
    @Test func 问着时改的名单与暂停不被盖掉() async throws {
        let rig = try await reset([], Policy(keep: 30)), apps = [ExcludedApp(bundleID: "com.example.vault", name: "密码")]
        rig.fakes.prompts.answer = { _ in
            try? rig.preferences.save(HistorySettings(policy: Policy(keep: 30), excluded: apps, isPaused: true))
            return Answer(button: "start", choice: "365")
        }
        #expect(try await consent(rig, by: "开关"))
        #expect(rig.saved == HistorySettings(policy: Policy(keep: 365), excluded: apps, isPaused: true, consentedAt: rig.clock.now))
    }
    /// 确认窗不挡设置窗。答应的只是菜单里那一项，上限以设置里刚改的为准，不能拿问之前的盖回去。
    @Test(arguments: ["开关", "菜单"], ["30", "365"]) func 问着时在设置里改了上限_不被盖掉(entry: String, choice: String) async throws {
        for hasDatabase in [true, false] {
            let rig = hasDatabase ? try await reset([], Policy(keep: 30)) : try Rig(consented: false) { $0.policy = Policy(keep: 30) }
            try await agree(rig, by: entry, choice) { $0.policy.count = nil; $0.policy.megabytes = nil }
            #expect(rig.saved.policy == Policy(keep: Int(choice), count: nil, megabytes: nil) && rig.saved.consentedAt != nil, "\(hasDatabase) \(rig.saved.policy)")
            // 从开关答应的这时还没建库，建库时用偏好里的。
            if hasDatabase || entry == "菜单" { #expect(try await policy(in: rig) == Policy(keep: Int(choice), count: nil, megabytes: nil)) }
        }
    }
    /// 有记录时没有菜单，全都以设置里刚改的为准，一条也不删。
    @Test(arguments: ["开关", "菜单"]) func 问着时在设置里改了策略_有记录_照新的(entry: String) async throws {
        let rig = try await reset([Stock(count: 128, daysAgo: 20)], Policy(keep: 30)), new = Policy(keep: 365, count: 5000, megabytes: nil)
        try await agree(rig, by: entry, nil) { $0.policy = new }
        #expect(rig.fakes.prompts.asked.count == 1 && rig.fakes.prompts.asked[0].choice == nil && rig.saved.policy == new && rig.saved.consentedAt != nil)
        #expect(try await policy(in: rig) == new && rig.stored() == 128)
    }
    /// 窗开着时在设置里这样改，再答应。开起来的已经停掉。
    private func agree(_ rig: Rig, by entry: String, _ choice: String?, whileOpen edit: @escaping (inout HistorySettings) -> Void) async throws {
        let window = Gate(), context = rig.bench.settingsContext(for: Rig.id)
        rig.fakes.prompts.window = window
        rig.fakes.prompts.answer = { _ in Answer(button: "start", choice: choice) }
        if entry == "菜单" { _ = try rig.make() }
        let asking = Task { try await consent(rig, by: entry) }
        #expect(await eventually { rig.fakes.prompts.asked.count == 1 })
        try await HistoryDesk(context).apply(edit)
        window.open()
        #expect(try await asking.value)
        context.close()
        guard entry == "菜单" else { return }
        #expect(rig.bench.instance(HistoryComponent.self)?.settings == rig.saved)
        try await rig.bench.runtime.disable([Rig.id])
    }
}

/// 只读得到，存不进去，数得出存过几次。与首次打开窗用的那个一样。
@MainActor private final class Sealed: Preferences {
    private let real: any Preferences
    private(set) var saves = 0
    init(_ real: any Preferences) { self.real = real }
    func load<V: Decodable>(_ type: V.Type, migrate: (Int, Data) throws -> V) throws(ActionError) -> V? { try real.load(type, migrate: migrate) }
    func save<V: Encodable>(_ value: V) throws(ActionError) { saves += 1; throw .cancelled }
}
