import Contracts
import Foundation
import Observation
import Words

/// 「短语」卡片与它的表单。开着时经组件实例读写；关着时自己读文件，不写。
@MainActor @Observable final class PhrasesSettingsModel {
    struct Row: Identifiable, Equatable {
        var id: UUID
        var name: String
        /// 没起标题的没有：名称就是内容的开头。
        var preview: String?
    }
    enum Problem: Equatable { case unreadable, tooNew }

    /// 打开着的那张表单。
    @Observable final class Draft: Identifiable {
        let id = UUID()
        /// nil 是新建。
        let original: Phrase?
        var title: String { didSet { if title.contains(where: \.isNewline) { title = title.split(whereSeparator: \.isNewline).joined(separator: " ") } } }
        var text: String
        var failure: String?
        var isSaving = false
        /// 新建时已经存满了。
        fileprivate(set) var isFull = false
        init(_ original: Phrase?) {
            self.original = original
            title = original?.title ?? ""; text = original?.text ?? ""
        }
        var isDirty: Bool { title != original?.title ?? "" || text != original?.text ?? "" }
        var titleExcess: String? { Self.excess(title.count - Phrase.titleLimit) }
        var textExcess: String? { Self.excess(text.count - Phrase.textLimit) }
        var canSave: Bool { !isSaving && !isFull && titleExcess == nil && textExcess == nil && !text.allSatisfy(\.isWhitespace) }
        private static func excess(_ count: Int) -> String? { count > 0 ? tr("超出 \(count) 个字") : nil }
    }

    private(set) var rows: [Row] = []
    private(set) var problem: Problem?
    private(set) var isEnabled: Bool
    private(set) var isLoaded = false
    var draft: Draft?
    /// 键盘停着的那一行。
    var selection: UUID?

    @ObservationIgnored private var phrases: [Phrase] = []
    @ObservationIgnored private let context: SettingsContext
    @ObservationIgnored private var watching: Subscription?
    @ObservationIgnored private var work: [UUID: Task<Void, Never>] = [:]
    /// 带来的参数，读完短语才照着办。
    @ObservationIgnored private var pending: String?
    @ObservationIgnored private var round = 0
    /// 关着时读过以后记下目录改没改过，没改就不再读。
    @ObservationIgnored private var readWhileOff: Date??
    @ObservationIgnored private var isAsking = false

    init(context: SettingsContext) { self.context = context; isEnabled = context.isEnabled }

    var canEdit: Bool { isEnabled && problem == nil && isLoaded }

    // MARK: 页面

    func start() {
        guard watching == nil else { return }
        watching = context.changes.observe { [weak self] in self?.refresh() }
        readWhileOff = nil
        refresh()
    }
    /// 页面看不见了：退订，组件可以丢掉内存里的那份。
    func stop() {
        watching = nil; round += 1
        live?.showInSettings(false)
    }
    /// 等手上的读写做完，测试用。
    func settled() async { while let task = work.values.first { await task.value } }

    private var live: PhrasesComponent? { context.liveInstance() as? PhrasesComponent }
    private func run(_ body: @escaping @MainActor () async -> Void) {
        let id = UUID()
        work[id] = Task { await body(); work[id] = nil }
    }
    private func refresh() {
        isEnabled = context.isEnabled
        if let argument = context.takeArgument() { pending = argument }
        if isEnabled {
            readWhileOff = nil
            live?.showInSettings(true)
        } else {
            let stamp = context.folder(.content).flatMap { try? FileManager.default.attributesOfItem(atPath: $0.path)[.modificationDate] as? Date }
            if readWhileOff == .some(stamp) { return follow() }
            readWhileOff = .some(stamp)
        }
        run { [self] in await reload() }
    }
    private func reload() async {
        round += 1
        let round = round
        var found: [Phrase] = [], trouble: Problem?
        do throws(PhraseError) { found = try await read() } catch { trouble = error == .tooNew ? .tooNew : .unreadable }
        guard round == self.round else { return }
        phrases = found; problem = trouble; isLoaded = true
        rows = found.map(Self.row).sorted { Words.compare($0.name, $1.name) == .orderedAscending }
        if !rows.contains(where: { $0.id == selection }) { selection = nil }
        follow()
    }
    private static func row(_ phrase: Phrase) -> Row {
        let isTitled = phrase.title?.allSatisfy(\.isWhitespace) == false
        // 一行放不下几个字，不必折整段。
        return Row(id: phrase.id, name: phrase.name,
                   preview: isTitled ? String(phrase.text.prefix(200)).split(whereSeparator: \.isNewline).joined(separator: " ") : nil)
    }
    private func read() async throws(PhraseError) -> [Phrase] {
        if isEnabled, let component = await component() { return try await component.phrases() }
        guard let folder = context.folder(.content) else { return [] }
        return try await PhraseStore(folder: folder).all()
    }
    /// 没有实例就先让宿主建一个。建不出来是 nil。
    private func component() async -> PhrasesComponent? {
        if live == nil { _ = try? await context.perform("phrases.list.prepare") }
        if watching != nil { live?.showInSettings(true) }
        return live
    }

    // MARK: 从别处跳来

    private func follow() {
        guard isLoaded, let argument = pending else { return }
        pending = nil
        // 改到一半的不换掉。
        guard canEdit, draft?.isDirty != true, !isAsking else { return }
        if argument == PhrasesReveal.new {
            openNew()
        } else if argument.hasPrefix("\(PhrasesReveal.edit):") {
            draft = nil
            if let id = UUID(uuidString: String(argument.dropFirst(PhrasesReveal.edit.count + 1))) { edit(id) }
        }
    }

    // MARK: 键盘

    /// 到头就停住；还没选中时从第一行开始。
    func move(_ step: Int) {
        guard let first = rows.first else { return }
        selection = rows.firstIndex { $0.id == selection }.map { rows[min(max($0 + step, 0), rows.count - 1)].id } ?? first.id
    }
    func openSelected() { if let selection { edit(selection) } }

    // MARK: 表单

    func openNew() {
        guard canEdit else { return }
        let draft = Draft(nil)
        if phrases.count >= PhraseStore.limit { draft.isFull = true; draft.failure = Self.explain(.tooMany) }
        self.draft = draft
    }
    func edit(_ id: UUID) {
        guard canEdit, let phrase = phrases.first(where: { $0.id == id }) else { return }
        selection = id
        draft = Draft(phrase)
    }
    /// 改过的先问。
    func cancel() async {
        guard let draft, !draft.isSaving, !isAsking else { return }
        if draft.isDirty {
            isAsking = true
            defer { isAsking = false }
            let answer = await context.prompts.ask(Question(title: tr("不保存这条短语？"), buttons: [
                .init(id: "keep", title: tr("继续编辑"), role: .cancel), .init(id: "discard", title: tr("不保存"), role: .destructive)]))
            guard answer.button == "discard" else { return }
        }
        if self.draft === draft { self.draft = nil }
    }
    /// 存成了才关；没存成的话留着，字不丢。
    func save() async {
        guard let draft, draft.canSave else { return }
        draft.isSaving = true; draft.failure = nil
        defer { draft.isSaving = false }
        let now = Date()
        let phrase = Phrase(id: draft.original?.id ?? UUID(), title: draft.title.allSatisfy(\.isWhitespace) ? nil : draft.title, text: draft.text,
                            created: draft.original?.created ?? now, modified: now)
        do throws(PhraseError) {
            guard isEnabled, let component = await component() else { throw .failed }
            try await component.save(phrase)
        } catch { return draft.failure = Self.explain(error) }
        if self.draft === draft { self.draft = nil }
        selection = phrase.id
        await reload()
    }
    private static func explain(_ error: PhraseError) -> String {
        switch error {
        case .full: tr("没有保存：磁盘已满")
        case .tooMany: tr("已有 500 条，先删几条")
        case .unreadable: tr("短语读不出来")
        case .tooNew: tr("这些短语是新版 Popdo 存的")
        case .tooLong, .gone, .failed: tr("没有保存，再试一次")
        }
    }

    // MARK: 删除与重新开始

    func delete(_ id: UUID) async {
        guard canEdit, !isAsking, let row = rows.first(where: { $0.id == id }) else { return }
        isAsking = true
        defer { isAsking = false }
        let answer = await context.prompts.ask(Question(title: tr("删除「\(row.name)」？"), detail: tr("删除后无法找回。"), buttons: [
            .init(id: "cancel", title: tr("取消"), role: .cancel), .init(id: "delete", title: tr("删除"), role: .destructive)]))
        guard answer.button == "delete" else { return }
        do throws(PhraseError) {
            guard context.isEnabled, let component = await component() else { throw .failed }
            try await component.delete(id)
        } catch {
            if error != .gone { await tell(tr("没有删除"), error) }
        }
        await reload()
    }
    /// 读不出来的文件改名留着，从零条开始。
    func startOver() async {
        guard isEnabled, problem == .unreadable, !isAsking else { return }
        isAsking = true
        defer { isAsking = false }
        let answer = await context.prompts.ask(Question(title: tr("重新开始？"), detail: tr("读不出来的文件会改名留在原处，短语从零条开始。"), buttons: [
            .init(id: "cancel", title: tr("取消"), role: .cancel), .init(id: "start", title: tr("重新开始"), role: .primary)]))
        guard answer.button == "start" else { return }
        do throws(PhraseError) {
            guard context.isEnabled, let component = await component() else { throw .failed }
            try await component.startOver()
        } catch { await tell(tr("没有重新开始"), error) }
        await reload()
    }
    private func tell(_ title: String, _ error: PhraseError) async {
        let detail = error == .full ? tr("磁盘已满") : tr("再试一次")
        _ = await context.prompts.ask(Question(title: title, detail: detail, buttons: [.init(id: "close", title: tr("关闭"), role: .cancel)]))
    }
    func showInFinder() {
        guard let folder = context.folder(.content) else { return }
        (try? context.service(.files))?.reveal([folder.appending(path: "phrases.json")])
    }
}
