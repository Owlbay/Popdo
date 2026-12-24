import Contracts
import Foundation
import SpeechCommon

/// 能力 `.textInsertion`：写进开始听写时所在的输入框。
/// 不读写剪贴板，不发 ⌘V，不发回车；一张凭据最多写一次，核对不了就说「可能已插入」。
@MainActor public final class SystemTextInsertion: TextInsertion {
    private let owner: Owner, probe: any TextTargetProbe, wait: (Duration) async -> Void
    private var records: [UUID: TargetRecord] = [:]
    /// 有凭据时才听前台变化。
    private var watch: Subscription?, revoked: Subscription?

    public convenience init(owner: Owner) { self.init(owner: owner, probe: SystemTextTargetProbe()) { try? await Task.sleep(for: $0) } }
    init(owner: Owner, probe: any TextTargetProbe, wait: @escaping (Duration) async -> Void) {
        self.owner = owner; self.probe = probe; self.wait = wait
        revoked = owner.onRevoke { [weak self] in self?.records = [:]; self?.watch = nil }
    }

    public func capture() async -> InsertionTicket {
        guard owner.isActive else { return InsertionTicket(appName: nil) }
        let app = probe.front, ticket = InsertionTicket(appName: app?.name)
        records[ticket.id] = TargetRecord(app: app, isSecure: probe.isSecureInputOn)
        if watch == nil { watch = probe.frontChanges { [weak self] in self?.frontChanged($0) } }
        if let app, !app.isSelf, probe.isTrusted, case .focus(let focus) = await probe.read(app) { records[ticket.id]?.focus = focus }
        return ticket
    }
    /// 录音期间切走又切回来也算换了目标。自己的授权说明会短暂来到前台，不算；它若一直在前台，复核时照样不过。
    private func frontChanged(_ pid: pid_t) {
        guard pid != getpid() else { return }
        for (id, record) in records where record.app?.pid != pid { records[id]?.isSpent = true }
    }

    public func check(_ ticket: InsertionTicket) async -> InsertionBlock? {
        if case .blocked(let why) = await judge(ticket) { why } else { nil }
    }
    private func judge(_ ticket: InsertionTicket) async -> Verdict {
        var now = TargetState(isTrusted: probe.isTrusted)
        if now.isTrusted, let app = records[ticket.id]?.app, !app.isSelf, probe.front?.pid == app.pid { now.reading = await probe.read(app) }
        // 读的时候别处可能已经变了，其余的都在读完之后看。
        guard let record = records[ticket.id] else { return .blocked(.changed) }
        now.front = probe.front; now.isSecure = probe.isSecureInputOn; now.canPostKeys = probe.canPostKeys
        let verdict = InsertionRules.judge(record, now)
        if verdict == .blocked(.changed) { records[ticket.id]?.isSpent = true }
        return verdict
    }

    public func insert(_ text: String, into ticket: InsertionTicket) async throws(ActionError) -> InsertionOutcome {
        try owner.checkActive()
        let text = InsertionRules.plain(text)
        guard !text.isEmpty, case .open(let route, let control, let caret) = await judge(ticket), !Task.isCancelled,
              let pid = records[ticket.id]?.app?.pid else { throw .stale }
        // 先作废再写：之后不论成不成，这张凭据都写不了第二次，也不换另一条路。
        records[ticket.id]?.isSpent = true
        switch route {
        case .selectedText: await probe.setSelectedText(text, on: control)
        case .keys: probe.type(InsertionRules.pieces(text), to: pid)
        }
        // 对方可能过一会儿才处理完，最多等一秒。
        let deadline = ContinuousClock.now + .seconds(1)
        for turn in 0...10 where turn == 0 || ContinuousClock.now < deadline {
            if turn > 0 { await wait(.milliseconds(100)) }
            if let now = await probe.caret(of: control), InsertionRules.isWritten(text, from: caret, to: now) { return .inserted }
        }
        return .unverified
    }

    public func discard(_ ticket: InsertionTicket) {
        records[ticket.id] = nil
        if records.isEmpty { watch = nil }
    }
}
