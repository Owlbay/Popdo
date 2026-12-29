import AppKit
import Contracts
import ExternalRequests
import Observation
import Providers

/// 「服务」页的状态。配置、首选、测试结论全在 `ProviderDirectory`，这里只读现值，不另存一份。
@MainActor @Observable final class ProviderSettingsModel {
    /// 挂着的那张表单。先选类型再填，换的是内容，不是另开一张。
    @MainActor @Observable final class Sheet: Identifiable {
        /// 这次能选的类型；编辑时没有。
        let kinds: [ProviderKind]
        /// 从别处带来的用途，表单的「用于」预选它。
        let purpose: ServicePurpose?
        /// 选类型时停着的那一种，先停在第一种。
        var kind: ServiceKind?
        var form: ProviderFormModel?
        init(kinds: [ProviderKind], purpose: ServicePurpose? = nil) { self.kinds = kinds; self.purpose = purpose; kind = kinds.first?.id }
        init(form: ProviderFormModel) { kinds = []; purpose = nil; self.form = form }
    }
    struct Preference: Identifiable, Equatable {
        let id: ServicePurpose, choices: [ProviderChoice], selected: ServiceID?
        /// 现在的首选用不了的原因。不替用户换，提示他重选（SVC-01）。
        var trouble: String? { if case .blocked(let reason) = choices.first(where: { $0.id == selected })?.state { reason } else { nil } }
    }

    let directory: any ProviderDirectory
    private(set) var sheet: Sheet?
    /// 从别处定位来的那个用途。
    private(set) var revealed: ServicePurpose?
    /// 设首选之前正在测试的那个用途。
    private(set) var testing: ServicePurpose?
    @ObservationIgnored private let ask: ProviderDialogs.Ask
    @ObservationIgnored private let window: () -> NSWindow?
    @ObservationIgnored private var subscription: Subscription?
    @ObservationIgnored private var trial: Task<Void, Never>?
    @ObservationIgnored private var asking: Task<Void, Never>?
    /// 目录不是可观察的，它一变就加一，读过它的界面随之刷新。
    private var revision = 0

    /// - Parameter window: 设置窗，测试的确认框贴在它上面。
    init(directory: any ProviderDirectory, ask: @escaping ProviderDialogs.Ask, window: @escaping () -> NSWindow?) {
        self.directory = directory; self.ask = ask; self.window = window
    }
    func start() { subscription = subscription ?? directory.changes.observe { [weak self] in self?.revision += 1 }; revision += 1 }
    /// 离开本页：测试、取列表与询问一起停，填了一半的密钥随表单丢掉。
    func stop() {
        subscription = nil
        cancelTrial(); asking?.cancel(); asking = nil
        close()
    }

    // MARK: 显示

    var kinds: [ProviderKind] { _ = revision; return directory.kinds }
    var entries: [ProviderEntry] { _ = revision; return directory.entries }
    var isSystemOnly: Bool { _ = revision; return directory.isSystemOnly }
    /// 有外接服务可选的用途。
    var purposes: [ServicePurpose] { let kinds = kinds; return ServicePurpose.allCases.filter { purpose in kinds.contains { $0.uses.contains(purpose) } } }
    var preferences: [Preference] { purposes.map { Preference(id: $0, choices: directory.choices(for: $0), selected: directory.preferred(for: $0)) } }

    /// - Parameter anchor: `ServicePurpose` 的原始值；没有或不认得就不标。
    func reveal(_ anchor: String?) { revealed = anchor.flatMap(ServicePurpose.init(rawValue:)) }

    // MARK: 只用系统自带与首选

    func setSystemOnly(_ on: Bool) {
        let running = directory.inFlight
        guard on, running > 0 else { return directory.setSystemOnly(on) }
        guard asking == nil else { return }
        asking = Task {
            if await ProviderDialogs.confirmsSystemOnly(running: running, ask), !Task.isCancelled { directory.setSystemOnly(true) }
            if !Task.isCancelled { asking = nil }
        }
    }
    /// 没测试过的先测试，通过了才设；没通过的首选不变。
    func choose(_ id: ServiceID?, for purpose: ServicePurpose) {
        cancelTrial()
        guard let id, let choice = directory.choices(for: purpose).first(where: { $0.id == id }), choice.state == .needsTest, let draft = directory.draft(of: id) else {
            return set(id, for: purpose)
        }
        testing = purpose
        trial = Task {
            let test = await directory.test(draft, on: window())
            guard !Task.isCancelled else { return }
            testing = nil
            switch test.result {
            case .success: do throws(ActionError) { try directory.setPreferred(id, for: purpose) } catch { await explain(ProviderDialogs.text(for: error)) }
            case .failure(.cancelled), .failure(.systemOnly): break   // 用户自己停的
            case .failure(let error): await explain(error.text(service: choice.title, purpose: purpose, hasAppSecret: draft.kind.hasAppSecret), isKeyInvalid: error == .unauthorized)
            }
            if !Task.isCancelled { trial = nil }
        }
        func explain(_ reason: String, isKeyInvalid: Bool = false) async {
            // 等结果时用户可能已经在填别的表单，那就只说原因。
            if await ProviderDialogs.testFailed(choice.title, reason, isKeyInvalid: isKeyInvalid && sheet == nil, hasAppSecret: draft.kind.hasAppSecret, ask), !Task.isCancelled { edit(id, focus: .secret) }
        }
    }
    func cancelTrial() { trial?.cancel(); trial = nil; testing = nil }
    private func set(_ id: ServiceID?, for purpose: ServicePurpose) {
        do throws(ActionError) { try directory.setPreferred(id, for: purpose) } catch {
            let reason = ProviderDialogs.text(for: error)
            Task { await ProviderDialogs.failed(reason, ask) }
        }
    }

    /// 收回确认框里勾过的「不再询问」。
    func askAgain(_ id: ServiceID) { directory.setReviewConsent(nil, of: id) }

    // MARK: 表单

    func add() { sheet = Sheet(kinds: kinds) }
    /// 从别处直接来添加。只有一种可选就跳过选类型；一种也没有，或已经有一张开着，就什么也不做。
    /// - Parameters:
    ///   - anchor: `ServicePurpose` 的原始值。
    ///   - ids: 服务类型编号，空是这个用途的全部类型。
    func add(for anchor: String?, only ids: [String]) {
        guard sheet == nil, let purpose = anchor.flatMap(ServicePurpose.init(rawValue:)) else { return }
        let kinds = kinds.filter { $0.uses.contains(purpose) && (ids.isEmpty || ids.contains($0.id.rawValue)) }
        guard !kinds.isEmpty else { return }
        sheet = Sheet(kinds: kinds, purpose: purpose)
        if kinds.count == 1 { proceed() }
    }
    /// 选好类型，接着填。
    func proceed() {
        guard let sheet, let kind = sheet.kinds.first(where: { $0.id == sheet.kind }), let purpose = sheet.purpose ?? kind.uses.first else { return }
        sheet.form = form(ProviderDraft(kind, for: purpose), kind, title: kind.title)
    }
    /// 已经有一张在填时不换掉它，里面的内容会丢。
    func edit(_ id: ServiceID, focus: ProviderField.ID? = nil) {
        guard sheet == nil, let entry = entries.first(where: { $0.id == id }), let draft = directory.draft(of: id) else { return }
        // 这个版本不再支持的类型没有表单，仍要能查看和删除。
        let kind = kinds.first { $0.id == draft.kind } ?? ProviderKind(id: draft.kind, title: entry.service.name, symbol: entry.symbol, entrySymbol: entry.symbol, order: 0, fields: [])
        sheet = Sheet(form: form(draft, kind, title: entry.service.name, focus: focus))
    }
    private func form(_ draft: ProviderDraft, _ kind: ProviderKind, title: String, focus: ProviderField.ID? = nil) -> ProviderFormModel {
        ProviderFormModel(draft, kind, title: title, focus: focus, directory: directory, ask: ask) { [weak self] form in
            if self?.sheet?.form === form { self?.close() }   // 存得慢时，这里可能已经换了一张
        }
    }
    func close() { sheet?.form?.stop(); sheet = nil }
}
