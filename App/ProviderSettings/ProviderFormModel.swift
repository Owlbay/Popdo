import AppKit
import AppWords
import Contracts
import ExternalRequests
import Observation
import Providers

/// 正在填的一份服务。能不能存、测没测过都问 `ProviderDirectory`，改了哪一项、旧结果还算不算由它比对。
/// 新填的密钥只在 `draft` 里，表单收起就没了。
@MainActor @Observable final class ProviderFormModel {
    let kind: ProviderKind, title: String
    /// 打开时停在哪一格。
    let focus: ProviderField.ID?
    var isEditing: Bool { draft.id != nil }
    private(set) var draft: ProviderDraft
    private(set) var isSaving = false
    /// 有列表也自己填。
    private(set) var isManual = false
    /// 上一次测试、取列表、保存没成的原因，改了相关的格子就不再显示。
    private(set) var testFailure: ExternalError?
    private(set) var listFailure: ExternalError?
    private(set) var saveFailure: String?
    private var testing: Task<Void, Never>?
    private var listing: Task<Void, Never>?
    @ObservationIgnored private var removing: Task<Void, Never>?
    /// 停下来没在打字的格子。边打边报错只会闪。
    private var settled: Set<ProviderField.ID>
    /// 目录变了就加一，见 `ProviderSettingsModel`。
    private var revision = 0
    @ObservationIgnored private let directory: any ProviderDirectory
    @ObservationIgnored private let ask: ProviderDialogs.Ask
    @ObservationIgnored private let onClose: (ProviderFormModel) -> Void
    @ObservationIgnored private var subscription: Subscription?
    /// 表单自己的窗口，确认框与提示窗贴在它上面。
    @ObservationIgnored var window: () -> NSWindow? = { nil }

    init(_ draft: ProviderDraft, _ kind: ProviderKind, title: String, focus: ProviderField.ID?, directory: any ProviderDirectory, ask: @escaping ProviderDialogs.Ask, onClose: @escaping (ProviderFormModel) -> Void) {
        self.draft = draft; self.kind = kind; self.title = title; self.focus = focus
        self.directory = directory; self.ask = ask; self.onClose = onClose
        settled = draft.id == nil ? [] : Set(ProviderField.ID.allCases)
        subscription = directory.changes.observe { [weak self] in self?.revision += 1 }
    }
    /// 收起时调用。已经在存的让它存完，免得密钥进了钥匙串、配置却没有。
    func stop() { stopTest(); stopListing(); removing?.cancel(); subscription = nil }

    // MARK: 格子

    var isSystemOnly: Bool { _ = revision; return directory.isSystemOnly }
    /// 只用系统自带时，已有的服务只能改名（SVC-06）。
    var isLocked: Bool { isEditing && isSystemOnly }
    /// 没有名称一格的类型，编辑时也要能改名。
    var fields: [ProviderField] {
        let fields = (isEditing && !kind.fields.contains { $0.id == .name } ? [ProviderField(.name, tr("名称"), isRequired: false)] : []) + kind.fields
        return isLocked ? fields.filter { [.name, .model].contains($0.id) } : fields
    }
    func text(_ field: ProviderField.ID) -> String { (field == .secret ? draft.secret?.value : draft.values[field]) ?? "" }
    func set(_ text: String, for field: ProviderField.ID) {
        guard text != self.text(field) else { return }   // 输入框会把没变的值也写回来
        if field == .secret { draft.secret = text.isEmpty ? nil : Secret(text) } else { draft.values[field] = text }
        settled.remove(field)
        saveFailure = nil
        guard field != .name else { return }
        stopTest(); testFailure = nil
        if field != .model { stopListing(); listFailure = nil }
    }
    /// 离开这一格，或停了一会儿没打字。
    func settle(_ field: ProviderField.ID) {
        settled.insert(field)
        if field == .model, !text(.model).allSatisfy(\.isWhitespace) { isManual = false }   // 填好的排进列表里
    }
    var purpose: ServicePurpose {
        get { draft.purpose }
        set { if newValue != draft.purpose { draft.purpose = newValue; stopTest(); testFailure = nil; saveFailure = nil } }
    }
    func placeholder(_ field: ProviderField) -> String {
        if field.id == .secret, keepsSecret { return tr("已保存") }
        return field.isRequired || field.id == .name ? "" : tr("可不填")
    }
    private var keepsSecret: Bool { _ = revision; return directory.keepsSecret(draft) }
    private var problems: [ProviderField.ID: String] { _ = revision; return directory.problems(in: draft) }
    private var status: (connection: ConnectionState, capability: CapabilityState) { _ = revision; return directory.status(of: draft) }

    // MARK: 哪一格出了什么错

    /// 这次测试没通过的原因与它该落的格子；nil 是哪一格都不是。
    private var refusal: (field: ProviderField.ID?, text: String)? {
        let name = text(.name).allSatisfy(\.isWhitespace) ? kind.title : text(.name)
        if let error = testFailure ?? (status.connection == .invalidKey ? .unauthorized : nil) { return (kind.field(for: error), error.text(service: name, purpose: purpose, hasAppSecret: kind.id.hasAppSecret)) }
        if case .incompatible(let reason) = status.capability { return (kind.hasModels ? .model : nil, reason.text) }
        return nil
    }
    func failure(in field: ProviderField.ID) -> String? {
        if let refusal, refusal.field == field { return refusal.text }
        // 新添加时没填的格子一眼看得见，不必说；编辑时少了什么才要说。
        guard let problem = problems[field], settled.contains(field), isEditing || !text(field).allSatisfy(\.isWhitespace) else { return nil }
        return problem
    }
    /// 不属于任何一格的原因，写在最后。
    var failure: String? {
        if let saveFailure { return saveFailure }
        let shown = Set(fields.map(\.id))
        if let refusal, !isLocked, refusal.field.map(shown.contains) != true { return refusal.text }
        return isLocked ? nil : problems.filter { !shown.contains($0.key) }.values.sorted().first
    }

    // MARK: 模型

    /// 取到过的列表，不含自己填的那个。
    private var listed: [ModelOption] { _ = revision; var bare = draft; bare.values[.model] = nil; return directory.models(for: bare) }
    var showsModelMenu: Bool { !isManual && !listed.isEmpty }
    var models: [ModelOption] { _ = revision; return directory.models(for: draft) }
    /// 菜单里选中的那一项。列表里的都去掉了首尾空白，自己填的原文没有，不去掉就对不上。
    var pickedModel: String { text(.model).trimmingCharacters(in: .whitespacesAndNewlines) }
    var isListing: Bool { listing != nil }
    var canRefresh: Bool { !isSystemOnly && !isListing && !isSaving && problems.keys.allSatisfy { [.name, .model].contains($0) } }
    func fillByHand() { isManual = true }
    /// 列表什么时候取的，或这次为什么没取到。
    func listStatus(now: Date = .now) -> (text: String, isFailure: Bool)? {
        if isSystemOnly { return (tr("已设为只用系统自带"), false) }
        let time = directory.modelsUpdated(for: draft).map { date in
            let time = Self.time(date, now: now)
            return Words.language == .zhHans && time.first?.isNumber == true ? " " + time : time   // 中文与数字之间空一格，别的语言由句子自己空
        }
        guard let listFailure else { return time.map { (tr("列表更新于\($0)"), false) } }
        let reason = listFailure == .unreachable ? tr("没连上") : listFailure.text(service: text(.name).isEmpty ? kind.title : text(.name), purpose: purpose)
        return (time.map { Self.stale(reason, $0) } ?? reason, true)
    }
    /// 英文里有几种原因是两句，自带句号；后面还有话，去掉免得连写两个。
    static func stale(_ reason: String, _ time: String) -> String { let reason = reason.hasSuffix(".") ? String(reason.dropLast()) : reason; return tr("\(reason)，列表是\(time) 的") }
    /// 今天只写几点几分。
    static func time(_ date: Date, now: Date, calendar: Calendar = .current) -> String {
        func write(_ style: Date.FormatStyle) -> String { var style = style; style.calendar = calendar; style.timeZone = calendar.timeZone; return Words.date(date, style) }
        let clock = write(.init(time: .shortened))
        if calendar.isDate(date, inSameDayAs: now) { return clock }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(date, inSameDayAs: yesterday) { return tr("昨天 \(clock)") }
        guard calendar.isDate(date, equalTo: now, toGranularity: .year) else { return write(.init(date: .abbreviated, time: .shortened)) }
        // 中文连在一起写时，系统把钟点补成「09:05」，与上面几种不一样。
        return Words.language == .zhHans ? "\(write(.dateTime.month().day())) \(clock)" : write(.dateTime.month().day().hour().minute())
    }
    /// 只在用户点了刷新时联网（SVC-03）。
    func refresh() {
        guard canRefresh else { return }
        listFailure = nil
        let asked = draft
        listing = Task {
            let result: Result<ModelList, ExternalError>
            do throws(ExternalError) { result = .success(try await directory.refreshModels(for: asked)) } catch { result = .failure(error) }
            guard !Task.isCancelled else { return }   // 期间改了地址或密钥，或表单已收起
            listing = nil
            switch result {
            case .success(let list): draft.models = list; isManual = false
            case .failure(.cancelled), .failure(.systemOnly): break
            case .failure(let error): listFailure = error
            }
        }
    }
    private func stopListing() { listing?.cancel(); listing = nil }

    // MARK: 测试

    var isTesting: Bool { testing != nil }
    var isVerified: Bool { let status = status; return !isSystemOnly && status.connection == .ok && status.capability == .verified }
    /// 上次没通过，按钮写「重新测试…」。
    var wasRefused: Bool { refusal != nil }
    var canTest: Bool { !isSystemOnly && !isSaving && !isTesting && problems.isEmpty }
    func test() {
        guard canTest else { return }
        testFailure = nil; saveFailure = nil
        let asked = draft
        testing = Task {
            let test = await directory.test(asked, on: window())
            guard !Task.isCancelled else { return }   // 期间改了内容，这次的结果不算
            testing = nil
            switch test.result {
            case .success: draft.test = test
            case .failure(.cancelled), .failure(.systemOnly): break
            case .failure(let error): draft.test = test; testFailure = error
            }
        }
    }
    func stopTest() { testing?.cancel(); testing = nil }

    // MARK: 保存与删除

    var canSave: Bool { !isSaving && !isTesting && problems.isEmpty }
    func save() {
        guard canSave else { return }
        isSaving = true; saveFailure = nil
        stopListing()
        let asked = draft
        Task {
            do throws(ActionError) { try await directory.save(asked); onClose(self) } catch { saveFailure = ProviderDialogs.text(for: error) }
            isSaving = false
        }
    }
    func remove() {
        guard let id = draft.id, !isSaving else { return }
        stopTest(); stopListing()
        isSaving = true
        removing = Task {
            defer { isSaving = false }
            guard await ProviderDialogs.confirmsRemoval(of: title, ask, on: window()), !Task.isCancelled else { return }
            do throws(ActionError) { try await directory.remove(id); onClose(self) } catch {
                let reason = ProviderDialogs.text(for: error)
                guard directory.configuration(of: id) == nil else { saveFailure = reason; return }
                // 服务已经没了，只是密钥没删干净：表单没有东西可编辑，另外说一声。收起表单会取消这个任务，所以另起一个。
                onClose(self)
                Task { [ask] in await ProviderDialogs.failed(reason, ask) }
            }
        }
    }
    func cancel() { onClose(self) }
}
