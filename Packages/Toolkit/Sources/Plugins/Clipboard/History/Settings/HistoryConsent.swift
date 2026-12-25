import Contracts
import Foundation

/// 开启前确认（画板 ClipFirst）。功能页的开关、首次打开窗、没有同意就按了快捷键，三处都走这一份。
@MainActor public enum HistoryConsent {
    /// 已经同意过直接放行；否则问一次，同意就把时间与所选保存时间写进设置。
    public static func confirm(_ context: SettingsContext) async -> Bool {
        // 库的事归开启时去办，开不成那边会说，也能重试。
        if HistoryDesk.load(context.preferences).consentedAt != nil { return true }
        // 旧格式的库要先升级，同意才存得下；升不成就不问。
        do throws(ActionError) { try await HistoryDesk.upgrade(context.folder(.content), context.preferences) } catch { return false }
        return await confirm(context.prompts, context.preferences, try? context.service(.historyEnvironment))
    }
    static func confirm(_ prompts: any Prompts, _ preferences: any Preferences, _ environment: HistoryEnvironment?) async -> Bool {
        var settings = HistoryDesk.load(preferences)
        if settings.consentedAt != nil { return true }
        let answer = await prompts.ask(question(settings))
        guard answer.button == "start" else { return false }
        if let days = answer.choice.flatMap(Int.init) { settings.policy.keepAll(days) }
        settings.consentedAt = environment?.now() ?? Date()
        do { try preferences.save(settings.normalized) } catch { return false }
        if let feed = environment?.feed { await tryReading(feed) }
        return true
    }
    /// 唯一当着用户的面读剪贴板的时机：系统要询问就在这时问。读到什么都丢掉，之前的内容不补录。
    static func tryReading(_ feed: any PasteboardFeed) async {
        _ = await feed.snapshot(expecting: feed.changeCount) { $0.types.isDisjoint(with: Screening.marks) && !$0.types.contains(Screening.remote) }
    }

    static func question(_ settings: HistorySettings) -> Question {
        let policy = settings.policy, limit = switch (policy.count, policy.megabytes.map { RowText.size($0 << 20) }) {
        case (let count?, let size?): "最多 \(count) 条、\(size)"
        case (let count?, nil): "最多 \(count) 条，容量不限"
        case (nil, let size?): "最多 \(size)，条数不限"
        case (nil, nil): "条数、容量不限"
        }
        return Question(title: "从现在起记录复制的内容？", rows: [
            .init(symbol: "", title: "记录", text: "文本、网址、图片、文件"),
            .init(symbol: "", title: "跳过", text: "标为机密、来源不明的内容"),
            .init(symbol: "", title: "保存", text: limit),
            .init(symbol: "", title: "注意", text: "没标为机密的密码也会记下，复制前先暂停\n连续快速复制可能漏记"),
        ], choice: .init(label: "保存", options: Policy.days.prefix(3).map { .init(id: "\($0)", title: "\($0) 天") }, selected: "\(policy[.text] ?? 0)"),
           buttons: [.init(id: "cancel", title: "取消", role: .cancel), .init(id: "start", title: "开始记录", role: .primary)])
    }
}

public enum ClearScope: Sendable { case unfavorited, everything }

/// 删东西之前的两个询问（画板 ClipDialogs）。
@MainActor enum HistoryQuestions {
    /// - Parameter summary: nil 是数不出来。
    /// - Returns: nil 即取消。
    static func clear(_ summary: HistorySummary?, _ prompts: any Prompts) async -> ClearScope? {
        var buttons = [Question.Button(id: "cancel", title: "取消", role: .cancel), .init(id: "all", title: "全部删除", role: .destructive)]
        // 全是收藏或没有收藏时，两个按钮是同一个意思或什么也不删。
        if let summary, summary.favorites > 0, summary.favorites < summary.count { buttons.append(.init(id: "rest", title: "只删未收藏的", role: .destructive)) }
        let amount = summary.map { $0.isUnreadable ? "历史读不出来，会全部删除" : "共 \(RowText.count($0.count))" + ($0.favorites > 0 ? "，其中 \(RowText.count($0.favorites))收藏" : "") } ?? "会全部删除"
        switch await prompts.ask(Question(title: "清除剪贴板历史？", detail: amount + "。删除后无法找回。", buttons: buttons)).button {
        case "all": return .everything
        case "rest": return .unfavorited
        default: return nil
        }
    }
    /// - Parameter kind: 只改这一种类型的保存时间；nil 是改统一的那一项。
    static func lower(to limit: String, of kind: HistoryKind? = nil, _ impact: HistoryDesk.Impact, _ prompts: any Prompts) async -> Bool {
        var detail = "会立即删除 \(RowText.count(impact.removed))更早的记录，收藏不受影响。"
        if impact.favoritesExceed { detail += "收藏已经超过这个上限，新复制的内容不会存进历史。" }
        return await prompts.ask(Question(title: "\(kind?.title ?? "")只保存 \(limit)？", detail: detail, buttons: [
            .init(id: "cancel", title: "取消", role: .cancel), .init(id: "change", title: "删除并更改", role: .destructive),
        ])).button == "change"
    }
}
