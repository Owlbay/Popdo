import Contracts
import Foundation
import Words

/// 常用短语：搜到就能复制。没有后台活动；短语只在搜索时留在内存里，内容不写进日志与偏好。
public final class PhrasesComponent: SearchProviding {
    public nonisolated static let manifest = ComponentManifest(
        id: "phrases.list", title: name("常用短语"), summary: tr("存下常用的文字，搜到就能复制"), enabledByDefault: true,
        actions: [
            ActionDescriptor(id: "phrases.list.new", title: name("新建短语…"), aliases: synonyms("片段、常用语、快捷短语、模板"), symbol: "text.badge.plus"),
            // 不显示：设置页用它建好实例，随后直接调用。
            ActionDescriptor(id: "phrases.list.prepare", title: name("准备短语"), symbol: "text.quote", entries: [.settings]),
        ],
        optional: [Capability.dataFolder.id, Capability.clipboard.id, Capability.reveal.id, Capability.files.id],
        symbol: "text.quote", data: [DataDeclaration(kind: .content, title: tr("常用短语"))],
        sources: [SearchSourceDescriptor(id: "phrases", title: tr("短语"), order: 15, leadsFiles: true)])

    private let context: ComponentContext
    private var owner: Owner { context.owner }
    /// 用到才建：建它要领数据目录。
    private var store: PhraseStore?
    /// 备好了拿来比的，面板收起就丢掉。
    private var loaded: PhraseSearch?
    /// 正开着的那次面板。
    private var session: UUID?
    /// 设置页开着时不把短语从内存里丢掉。
    private var isShownInSettings = false
    /// 改一次短语加一，读到一半的那一份就不留了。
    private var revision = 0
    /// 换一次词加一。旧的查询凭它知道自己过时了，不论有没有人取消它。
    private var round = 0
    /// 在查的、在丢内存的，收尾时等它们。
    private(set) var work: [UUID: Task<Void, Never>] = [:]

    public init(context: ComponentContext) throws(ActionError) { self.context = context }

    public func perform(_ call: Invocation) async throws(ActionError) -> Content {
        switch call.action {
        case "phrases.list.new": try context.service(.reveal).reveal(PhrasesReveal.target(PhrasesReveal.new))
        case "phrases.list.prepare": break
        default: throw .notAccepted
        }
        return .empty
    }

    public func shutdown() async throws(ActionError) {
        round += 1; session = nil; loaded = nil; isShownInSettings = false
        let running = Array(work.values)
        running.forEach { $0.cancel() }
        for task in running { await task.value }
        store = nil
    }

    // MARK: 查询

    public func search(_ source: String, _ request: SearchRequest, update: @escaping @MainActor (SearchBatch) -> Void) -> Task<Void, Never>? {
        round += 1; session = request.session
        work.values.forEach { $0.cancel() }
        guard request.tokens.isEmpty, !request.text.allSatisfy(\.isWhitespace) else { update(SearchBatch(items: [], isFinal: true)); return nil }
        let round = round, text = request.text
        // 已经在内存里的，名称命中的当场给。
        let ready = loaded.map { ($0, $0.named(text)) }
        if let ready { update(batch(ready.1, isFinal: false)) }
        return track { [self] in
            @MainActor func isWanted() -> Bool { !Task.isCancelled && owner.isActive && self.round == round }
            do throws(ActionError) {
                let search: PhraseSearch, named: [PhraseSearch.Hit]
                if let ready { (search, named) = ready } else {
                    search = try await load()
                    guard isWanted() else { return }
                    named = search.named(text)
                    update(batch(named, isFinal: false))
                }
                let all = try await owner.run(tr("查短语内容"), work: { try search.adding(contentOf: text, to: named) }, commit: { $0 })
                if isWanted() { update(batch(all, isFinal: true)) }
            } catch {
                // 不当作失败交出去：面板会画「重试」，而重试没有用。
                if isWanted() { update(SearchBatch(items: [], isFinal: true, notices: [unreadable])) }
            }
        }
    }
    public func searchEnded(_ session: UUID) {
        guard self.session == session else { return }
        self.session = nil; round += 1; loaded = nil
        let running = Array(work.values)
        running.forEach { $0.cancel() }
        track { [self] in
            // 在读的读完才丢，不然它又留下一份。
            for task in running { await task.value }
            await forgetIfIdle()
        }
    }
    @discardableResult private func track(_ body: @escaping @MainActor () async -> Void) -> Task<Void, Never> {
        let id = UUID(), task = Task { await body(); work[id] = nil }
        work[id] = task
        return task
    }

    // MARK: 短语

    private func openStore() throws(ActionError) -> PhraseStore {
        if let store { return store }
        let new = PhraseStore(folder: try context.service(.dataFolder).url(.content))
        store = new
        return new
    }
    private func load() async throws(ActionError) -> PhraseSearch {
        let store = try openStore(), revision = revision
        let search = try await owner.run(tr("读短语"), work: { await PhraseSearch(try await store.all()) }, commit: { $0 })
        if session != nil, self.revision == revision { loaded = search }
        return search
    }
    /// 面板与设置页都没开着，就不把短语留在内存里。
    private func forgetIfIdle() async { if session == nil, !isShownInSettings { await store?.forget() } }

    // MARK: 设置页

    func showInSettings(_ isShown: Bool) {
        isShownInSettings = isShown
        if !isShown { track { [self] in await forgetIfIdle() } }
    }
    func phrases() async throws(PhraseError) -> [Phrase] { try await settingsStore().all() }
    func save(_ phrase: Phrase) async throws(PhraseError) {
        defer { changed() }
        try await settingsStore().save(phrase)
    }
    func delete(_ id: UUID) async throws(PhraseError) {
        defer { changed() }
        try await settingsStore().delete(id)
    }
    func startOver() async throws(PhraseError) {
        defer { changed() }
        try await settingsStore().startOver()
    }
    /// 停用了的不读不写。
    private func settingsStore() throws(PhraseError) -> PhraseStore {
        guard owner.isActive, let store = try? openStore() else { throw .failed }
        return store
    }
    /// 面板手里比着的那一份过时了。
    private func changed() { loaded = nil; revision += 1 }

    /// 按编号重新取全文：列出来以后可能改过、删掉了。
    private func copy(_ id: UUID) async throws(ActionError) {
        let store = try openStore()
        let found: Result<String?, PhraseError> = try await owner.run(tr("读短语"), work: {
            do throws(PhraseError) { return .success(try await store.all().first { $0.id == id }?.text) } catch { return .failure(error) }
        }, commit: { $0 })
        // 面板先收起、动作后做，这一读又留下了一份。
        await forgetIfIdle()
        guard case .success(let text) = found else { throw .failed(.file, tr("短语读不出来")) }
        guard let text else { throw .failed(.file, tr("这条短语已删除")) }
        try await context.service(.clipboard).write(.text(text))
    }

    // MARK: 一行

    private func batch(_ hits: [PhraseSearch.Hit], isFinal: Bool) -> SearchBatch {
        SearchBatch(items: hits.prefix(PhraseSearch.limit).map(row), isFinal: isFinal,
                    status: hits.count > PhraseSearch.limit ? tr("短语只列出前 \(String(PhraseSearch.limit)) 条") : nil)
    }
    private func row(_ hit: PhraseSearch.Hit) -> SearchResult {
        let id = hit.id
        return SearchResult(id: id.uuidString, title: hit.name, icon: .symbol("text.quote"), subtitle: hit.detail, origin: tr("常用短语"), level: hit.level,
                            accessories: [.tag(tr(key: .init("phrase.tag", defaultValue: "短语", comment: "搜索结果行尾的小标签：这一条是短语")))],
                            actions: [
                                action("copy", tr("复制"), "doc.on.doc", failure: tr("没有复制")) { this throws(ActionError) in try await this.copy(id) },
                                action("edit", tr("编辑…"), "pencil") { this throws(ActionError) in try this.context.service(.reveal).reveal(PhrasesReveal.target(editing: id)) },
                            ], subtitleKeepsStart: true)
    }
    private var unreadable: SearchNotice {
        SearchNotice(id: "unreadable", text: tr("短语读不出来"),
                     button: action("settings", tr(key: .init("notice.settings", defaultValue: "去设置", comment: "按钮：短语读不出来时打开设置里的「常用短语」")), "gearshape") { this throws(ActionError) in
                         try this.context.service(.reveal).reveal(PhrasesReveal.target())
                     })
    }
    private func action(_ id: String, _ title: String, _ symbol: String, failure: String? = nil,
                        _ run: @escaping @MainActor @Sendable (PhrasesComponent) async throws(ActionError) -> Void) -> SearchResult.Action {
        SearchResult.Action(id: id, title: title, symbol: symbol, failureTitle: failure, effect: .run { [weak self] () throws(ActionError) in
            guard let self else { throw .stale }
            try await run(self)
        })
    }
}
