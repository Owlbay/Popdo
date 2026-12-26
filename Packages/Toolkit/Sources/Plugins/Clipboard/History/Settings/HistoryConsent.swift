import Contracts
import Foundation
import Words

/// 开启前确认（画板 ClipFirst、ClipFirstForever、ClipFirstAgain）。功能页的开关、首次打开窗、没有同意就按了快捷键，三处都走这一份。
@MainActor public enum HistoryConsent {
    private static let notOpened = tr("历史打不开，再试一次")

    /// 已经同意过直接放行；否则问一次，同意就把时间与所选保存时间写进设置。库打不开时说一句，不问也不存。
    public static func confirm(_ context: SettingsContext) async -> Bool {
        let environment = try? context.service(.historyEnvironment), clock = environment?.now
        do throws(ActionError) {
            return try await confirm(context.prompts, context.preferences, environment) {
                HistoryDesk(live: context.liveInstance(), preferences: $0, folder: context.folder(.content), now: { clock?() ?? Date() })
            }
        } catch {
            let text = if case .failed(_, let text) = error { text } else { notOpened }
            _ = await context.prompts.ask(Question(title: text, buttons: [.init(id: "close", title: tr("关闭"), role: .cancel)]))
            return false
        }
    }
    /// - Parameter desk: 用这份偏好去看库、改库。
    static func confirm(_ prompts: any Prompts, _ preferences: any Preferences, _ environment: HistoryEnvironment?, _ desk: (any Preferences) -> HistoryDesk) async throws(ActionError) -> Bool {
        // 同意过的，库的事归开启时去办，开不成那边会说，也能重试。
        if HistoryDesk.load(preferences).consentedAt != nil { return true }
        do throws(ActionError) {
            let found = try await look(desk(Unsaved(preferences)))
            let answer = await prompts.ask(question(found.policy, count: found.count))
            guard answer.button == "start" else { return false }
            // 问着的时候别处已经同意并开始记了：不能再拿这边选的去改它的。
            if HistoryDesk.load(preferences).consentedAt != nil { return true }
            let desk = desk(preferences)
            try desk.checkSettled()     // 问着的时候可能停用了
            // 先确认偏好存得下，再写库，最后写同意。首次打开窗的预演存不下，到这里就停，库不动。
            guard save(preferences, { _ in }) else { return false }
            // 这个窗不挡设置窗，问着的时候上限可能改过：以现在生效的为准，只改菜单里选的这一项，不拿问之前的盖回去。
            _ = try await desk.policy()
            if found.count == 0, let days = answer.choice.flatMap(Int.init) { try await desk.apply { $0.policy.keepAll(days == 0 ? nil : days) } }
            try desk.checkSettled()     // 写着的时候也可能停用
            let policy = desk.settings().policy
            guard save(preferences, { $0.policy = policy; $0.consentedAt = environment?.now() ?? Date() }) else { return false }
        } catch {
            switch error {
            case .disabled, StoreError.unreadable.shown: throw error
            default: throw .failed(.file, notOpened)
            }
        }
        if let feed = environment?.feed { await tryReading(feed) }
        return true
    }
    /// 库里的策略与条数；还没有库时是偏好里的与 0。看不成就抛：存了同意会带上默认的 7 天，以后被当成用户选的。
    private static func look(_ desk: HistoryDesk) async throws(ActionError) -> (policy: Policy, count: Int) {
        let policy = try await desk.policy()
        guard let usage = await desk.usage() else { throw .stale }
        if usage.isUnreadable { throw StoreError.unreadable.shown }
        return (policy, usage.count)
    }
    /// 现取现改：问着的时候暂停、名单可能改过。
    private static func save(_ preferences: any Preferences, _ edit: (inout HistorySettings) -> Void) -> Bool {
        var settings = HistoryDesk.load(preferences)
        edit(&settings)
        do { try preferences.save(settings.normalized); return true } catch { return false }
    }
    /// 唯一当着用户的面读剪贴板的时机：系统要询问就在这时问。读到什么都丢掉，之前的内容不补录。
    static func tryReading(_ feed: any PasteboardFeed) async {
        _ = await feed.snapshot(expecting: feed.changeCount) { $0.types.isDisjoint(with: Screening.marks) && !$0.types.contains(Screening.remote) }
    }

    /// - Parameter count: 已有几条。有就沿用库里的策略，不给选：要改到设置里改，那里会说清楚要删几条。
    static func question(_ policy: Policy, count: Int) -> Question {
        // 英文这句会折行，数字和单位拆在两行看不懂。中文一行放得下，照旧。
        func whole(_ amount: String) -> String { Words.language == .zhHans ? amount : amount.replacingOccurrences(of: " ", with: "\u{A0}") }
        let limit = switch (policy.count.map { whole(RowText.count($0)) }, policy.megabytes.map { whole(RowText.capacity($0)) }) {
        case (let count?, let size?): tr("最多 \(count)、\(size)")
        case (let count?, nil): tr("最多 \(count)，容量不限")
        case (nil, let size?): tr("最多 \(size)，条数不限")
        case (nil, nil): tr("条数、容量不限")
        }
        let days = HistoryKind.allCases.map { policy[$0] }, time = Set(days).count > 1 ? tr("按类型") : days[0].map(RowText.days) ?? tr("不限时间")
        // 没有记录而各类型不同时没有对应的一项，先选最短的，不替用户放宽。
        let keep = tr(key: .init("history.keep", defaultValue: "保存", comment: "保存多久、保存多少条"))
        let choice = Question.Choice(label: keep, options: Policy.days.map { .init(id: "\($0)", title: RowText.days($0)) } + [.init(id: "0", title: tr("不限时间"))],
                                     selected: "\(days.compactMap(\.self).min() ?? 0)", row: 2)
        return Question(title: tr("从现在起记录复制的内容？"), rows: [
            .init(symbol: "", title: tr(key: .init("history.records", defaultValue: "记录", comment: "开启确认里的行名：记录哪些东西")), text: tr("文本、网址、图片、文件")),
            .init(symbol: "", title: tr("跳过"), text: tr("标为机密、来源不明的内容")),
            .init(symbol: "", title: keep, text: count > 0 ? tr("\(time)，\(limit)，已有 \(RowText.count(count))") : limit),
            .init(symbol: "", title: tr(key: .init("history.note", defaultValue: "注意", comment: "开启确认里的行名：要留意的事")), text: tr("没标为机密的密码也会记下，复制前先暂停\n连续快速复制可能漏记")),
        ], choice: count > 0 ? nil : choice,
           buttons: [.init(id: "cancel", title: tr("取消"), role: .cancel), .init(id: "start", title: tr("开始记录"), role: .primary)])
    }
}
/// 只看不存：开库会把策略写回偏好，而首次打开窗的预演把存偏好当成答应了。
@MainActor private final class Unsaved: Preferences {
    private let real: any Preferences
    init(_ real: any Preferences) { self.real = real }
    func load<V: Decodable>(_ type: V.Type, migrate: (Int, Data) throws -> V) throws(ActionError) -> V? { try real.load(type, migrate: migrate) }
    func save<V: Encodable>(_ value: V) throws(ActionError) {}
}

public enum ClearScope: Sendable { case unfavorited, everything }

/// 删东西之前的两个询问（画板 ClipDialogs）。
@MainActor enum HistoryQuestions {
    /// - Parameter summary: nil 是数不出来。
    /// - Returns: nil 即取消。
    static func clear(_ summary: HistorySummary?, _ prompts: any Prompts) async -> ClearScope? {
        var buttons = [Question.Button(id: "cancel", title: tr("取消"), role: .cancel), .init(id: "all", title: tr("全部删除"), role: .destructive)]
        // 全是收藏或没有收藏时，两个按钮是同一个意思或什么也不删。
        if let summary, summary.favorites > 0, summary.favorites < summary.count { buttons.append(.init(id: "rest", title: tr("只删未收藏的"), role: .destructive)) }
        switch await prompts.ask(Question(title: tr("清除剪贴板历史？"), detail: detail(summary), buttons: buttons)).button {
        case "all": return .everything
        case "rest": return .unfavorited
        default: return nil
        }
    }
    private static func detail(_ summary: HistorySummary?) -> String {
        guard let summary else { return tr("会全部删除。删除后无法找回。") }
        if summary.isUnreadable { return tr("历史读不出来，会全部删除。删除后无法找回。") }
        let count = RowText.count(summary.count)
        return summary.favorites > 0 ? tr("共 \(count)，其中 \(RowText.count(summary.favorites))收藏。删除后无法找回。") : tr("共 \(count)。删除后无法找回。")
    }
    /// - Parameter kind: 只改这一种类型的保存时间；nil 是改统一的那一项。
    static func lower(to limit: String, of kind: HistoryKind? = nil, _ impact: HistoryDesk.Impact, _ prompts: any Prompts) async -> Bool {
        let removed = RowText.count(impact.removed)
        let detail = impact.favoritesExceed ? tr("会立即删除 \(removed)更早的记录，收藏不受影响。收藏已经超过这个上限，新复制的内容不会存进历史。") : tr("会立即删除 \(removed)更早的记录，收藏不受影响。")
        // 英文标题每个实词大写，「30 days」在这里要写成「30 Days」。
        let limit = Words.language == .en ? limit.split(separator: " ").map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ") : limit
        let title = kind.map { tr("\($0.title)只保存 \(limit)？") } ?? tr("只保存 \(limit)？")
        return await prompts.ask(Question(title: title, detail: detail, buttons: [
            .init(id: "cancel", title: tr("取消"), role: .cancel), .init(id: "change", title: tr("删除并更改"), role: .destructive),
        ])).button == "change"
    }
}
