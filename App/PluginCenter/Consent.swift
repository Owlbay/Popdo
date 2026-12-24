import Contracts
import Foundation

/// 首次打开窗里答应过的一次开启前确认。勾选时只问、只记在这里，点「开始」才落实；关窗就当没问过（QCK-01）。
struct Consent: Equatable {
    /// 问过的问题（按标题）与答复。
    var answers: [String: Answer] = [:]
    /// 确认里选了暂停或放开这个组件的全局键；没提就是 nil。
    var pausesKeys: Bool?

    /// 真的走一遍登记的确认，但垫着草稿：设置存不进去，全局键的暂停只记着，权限不申请。没答应返回 nil。
    @MainActor static func rehearse(_ context: SettingsContext, _ ask: @MainActor (SettingsContext) async -> Bool) async -> Self? {
        let prompts = Rehearsal(context.prompts, known: [:]), preferences = Sealed(context.preferences), keys = DraftKeys(context.shortcuts)
        let draft = context.replacing(preferences: preferences, prompts: prompts, permissions: QuietGate(context.permissions), shortcuts: keys)
        defer { draft.close() }
        // 走到要存了就是答应了；存不进去，后面的事（如读一次剪贴板）它自己就不做了。
        let isAgreed = await ask(draft)
        return isAgreed || preferences.wasSaving ? Self(answers: prompts.known, pausesKeys: keys.draft) : nil
    }
    /// 照勾选时的答复落实。这期间情况变了、问的不是同一句，就当面再问。权限仍不在这时申请，留到第一次用。
    @MainActor func settle(_ context: SettingsContext, _ ask: @MainActor (SettingsContext) async -> Bool) async -> Bool {
        let real = context.replacing(preferences: context.preferences, prompts: Rehearsal(context.prompts, known: answers), permissions: QuietGate(context.permissions), shortcuts: context.shortcuts)
        defer { real.close() }
        return await ask(real)
    }
}

/// 答过的照答，没答过的去问，并记下来。
@MainActor private final class Rehearsal: Prompts {
    private let real: any Prompts
    private(set) var known: [String: Answer]
    init(_ real: any Prompts, known: [String: Answer]) { self.real = real; self.known = known }
    func ask(_ question: Question) async -> Answer {
        if let answer = known[question.title] { return answer }
        let answer = await real.ask(question)
        known[question.title] = answer
        return answer
    }
}
/// 只读得到，存不进去。
@MainActor private final class Sealed: Preferences {
    private let real: any Preferences
    private(set) var wasSaving = false
    init(_ real: any Preferences) { self.real = real }
    func load<V: Decodable>(_ type: V.Type, migrate: (Int, Data) throws -> V) throws(ActionError) -> V? { try real.load(type, migrate: migrate) }
    func save<V: Encodable>(_ value: V) throws(ActionError) { wasSaving = true; throw .cancelled }
}
/// 暂停只记着，不真的撤键。
@MainActor private final class DraftKeys: Shortcuts {
    private let real: any Shortcuts
    private(set) var draft: Bool?
    init(_ real: any Shortcuts) { self.real = real }
    var changes: ChangeSignal { real.changes }
    var isOwnPaused: Bool { get { draft ?? real.isOwnPaused } set { draft = newValue } }
    func combo(for action: ActionID) -> KeyCombo? { real.combo(for: action) }
    func pauseGlobalKeys() -> Subscription { real.pauseGlobalKeys() }
}
/// 查得到，但不申请：首次打开窗不请求任何系统权限。
@MainActor private final class QuietGate: PermissionGate {
    private let real: any PermissionGate
    init(_ real: any PermissionGate) { self.real = real }
    var changes: ChangeSignal { real.changes }
    func isGranted(_ permission: Permission) -> Bool { real.isGranted(permission) }
    func wasAsked(_ permission: Permission) -> Bool { real.wasAsked(permission) }
    func request(_ permission: Permission) async throws(ActionError) -> Bool { real.isGranted(permission) }
}
