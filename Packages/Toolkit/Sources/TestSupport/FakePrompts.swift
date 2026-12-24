import Contracts

/// 询问窗替身。不显示任何东西，按 `answer` 作答。
@MainActor public final class FakePrompts {
    public private(set) var asked: [Question] = []
    /// 用户按了哪个；nil 即按 Esc 那个。
    public var answer: (Question) -> Answer? = { _ in nil }
    /// 设了就停在「窗开着」；与正式实现一样，Task 取消或组件停用时收起，按取消返回。
    public var window: Gate?
    public init() {}

    public func service(for owner: Owner) -> any Prompts { Door(fake: self, owner: owner) }
    private func ask(_ question: Question, _ owner: Owner) async -> Answer {
        guard let escape = question.escape else { preconditionFailure("「\(question.title)」：至多三个按钮，恰好一个 .cancel；没有的话要两个按钮、其中的 .primary 写明 isEscape") }
        let cancel = Answer(button: escape.id, choice: question.choice?.selected)
        guard owner.isActive else { return cancel }
        asked.append(question)
        return await window.stayOpen(for: owner) ? answer(question) ?? cancel : cancel
    }
    private final class Door: Prompts {
        let fake: FakePrompts, owner: Owner
        init(fake: FakePrompts, owner: Owner) { self.fake = fake; self.owner = owner }
        func ask(_ question: Question) async -> Answer { await fake.ask(question, owner) }
    }
}

extension Optional where Wrapped == Gate {
    /// 停在「窗开着」，到闸门放行、Task 取消或组件停用为止。返回 false 即被收起；没有闸门时不停。
    @MainActor func stayOpen(for owner: Owner) async -> Bool {
        if let gate = self {
            let (ended, end) = AsyncStream<Void>.makeStream()
            Task { await gate.wait(); end.yield() }
            let revoked = owner.onRevoke { end.yield() }
            for await _ in ended { break }
            revoked.cancel()
        }
        return !Task.isCancelled && owner.isActive
    }
}
