import AppKit
import AppWords
import Contracts
import Observation
import SwiftUI

/// 搜索面板里「交入一样东西」这一层：认清它、列出现在能做的、等用户选。不涉及窗口。
/// 只在用户拖入、⌘V、选图或点「使用剪贴板图片」的那一刻读一次；回到搜索或收起后什么都不留。
@MainActor @Observable final class IntakeModel {
    enum Stage {
        /// 参数是名称，先显示出来。
        case reading(String)
        case item(IntakeItem), failed(IntakeFailure)
    }
    struct Row: Identifiable {
        enum Job { case start(ActionDescriptor), open, preview, reveal, search(SearchToken) }
        let id: String, title: String, symbol: String, job: Job
    }
    /// 没有能用的动作时的那一行。`component` 是「去开启」要开的，nil 就没有按钮。
    struct Gap: Equatable { let text: String, component: ComponentID? }
    /// 从外壳借来的几样。测试各换各的，不碰真的剪贴板与文件面板。
    struct Access {
        var files: () -> (any FileAccess)?, images: () -> (any ImageFiles)?
        var board: () -> NSPasteboard
        /// 系统设成了不许本应用读剪贴板。
        var isDenied: () -> Bool
        var isRecovering: () -> Bool = { false }
        var enable: (ComponentID) async -> Void
        var look: @Sendable (IntakeParcel) async -> Result<IntakeItem, IntakeFailure> = IntakeProbe.look
    }

    /// nil 即没有交入，面板还是搜索。
    private(set) var stage: Stage?
    private(set) var rows: [Row] = []
    private(set) var selection: String?
    private(set) var gap: Gap?
    /// 选的动作没做成：原因写在面板里，不弹窗。
    private(set) var problem: Gap?
    /// 正在做选中的那个。解一张大图要一会儿，其间再按回车不算。
    private(set) var isRunning = false
    /// 文件面板开着。
    private(set) var isPicking = false
    /// 东西正拖在面板上。
    var isHovering = false { didSet { if isHovering != oldValue { onChange() } } }
    /// 刚粘贴或拖进来的那段文字。输入框里与它一字不差时，才列出收文字的动作：手敲的查询词不能交给会外发的动作（QCK-04）。
    @ObservationIgnored var handed: String?

    /// 画面变了，面板据此改高、换焦点。
    @ObservationIgnored var onChange: () -> Void = {}
    /// 动作已经受理，面板该收了。
    @ObservationIgnored var onFinish: () -> Void = {}
    /// 选了「在这里搜索」：面板回到搜索，停在这个文件夹里。
    @ObservationIgnored var onSearch: (SearchToken) -> Void = { _ in }
    /// 文件面板开着时搜索面板让到一边，选完再回来。
    @ObservationIgnored var stepAside: (Bool) -> Void = { _ in }

    let center: any CommandCenter
    private let owner: Owner, focus: FocusKeeper, access: Access
    /// 每交入一次换一个编号，旧编号的结果一律不收。
    @ObservationIgnored private var round = 0
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var picking: Task<URL?, Never>?

    init(center: any CommandCenter, owner: Owner, focus: FocusKeeper, access: Access) {
        self.center = center; self.owner = owner; self.focus = focus; self.access = access
    }

    // MARK: 给面板看的

    var isShowing: Bool { stage != nil }
    /// 失去键盘时不收起：用户可能正去别处再拿一个，或在答文件面板。
    var keepsPanel: Bool { isShowing || isPicking }
    var board: NSPasteboard { access.board() }
    var selected: Row? { rows.first { $0.id == selection } }

    // MARK: 交入

    /// 文字不归这里：它填进输入框，由面板处理。
    /// - Parameter needsImage: 从「使用剪贴板图片」来的，不是图片就当没有。
    func take(_ parcel: IntakeParcel, needsImage: Bool = false) {
        reset()
        if case .failure(let failure) = parcel { return show(.failed(needsImage && failure == .promise ? .noImage : failure)) }
        show(.reading(parcel.name))
        let mine = round
        task = Task { [access, weak self] in
            let result = await access.look(parcel)
            guard let self, mine == round, !Task.isCancelled else { return }
            switch result {
            case .success(let item) where needsImage && item.kind != .image: show(.failed(.noImage))
            case .success(var item):
                if let place = place(of: item) { item.detail = place.trail?.last?.title }   // 在哪个文件夹里，与搜索里写的一样
                show(.item(item))
            case .failure(let failure): show(.failed(failure))
            }
        }
    }
    func useClipboard() {
        if access.isDenied() { reset(); return show(.failed(.denied)) }
        switch IntakeDrop.accept(pasteboard: board, imageName: tr("剪贴板图片")) {
        case nil, .text: reset(); show(.failed(.noImage))
        case let parcel?: take(parcel, needsImage: true)
        }
    }
    /// 选一张图片。取消就回到搜索。
    func pick() async {
        guard !isPicking, let files = access.files() else { return }
        isPicking = true
        let mine = round, hold = focus.hold()   // 整段占着前台：中间交还一次，面板再上来时原应用会闪一下
        defer { hold.end() }
        stepAside(true)
        let request = FilePick(kind: .file(IntakeProbe.imageTypes.map(\.identifier)))
        let choice = Task { try? await files.pick(request).url }
        picking = choice
        let url = await choice.value
        isPicking = false; picking = nil
        guard mine == round else { return }   // 其间收起了，或又交入了别的
        if let url { take(.file(FileRef(url, grant: .openPanel))) } else { clear() }
        stepAside(false)
    }
    /// 回到搜索，放掉读到的内容。
    func clear() { reset(); onChange() }
    /// 面板收起。
    func close() { reset(); picking?.cancel(); handed = nil; isHovering = false }

    private func reset() {
        round += 1
        task?.cancel(); task = nil
        stage = nil; rows = []; selection = nil; gap = nil; problem = nil; isRunning = false
    }
    private func show(_ stage: Stage) {
        self.stage = stage
        rebuild()
        onChange()
        announce()
    }

    // MARK: 列什么

    /// 功能开关或会话变了。正在看的内容不重读，只重列能做的。
    func refresh() {
        guard case .item = stage else { return }
        rebuild()
        onChange()
    }
    private func rebuild() {
        guard case .item(let item) = stage else { return }
        let old = rows
        (rows, gap) = offer(for: item)
        // 选中的动作没了就空着，不让回车落到顶上来的另一个（HST-04）。原来一个都没有的除外。
        if old.isEmpty { selection = rows.first?.id } else if selected == nil { selection = nil }
    }
    private func offer(for item: IntakeItem) -> ([Row], Gap?) {
        let plain = item.file == nil ? [] : [Row(id: "open", title: tr("打开"), symbol: item.symbol, job: .open), Row(id: "preview", title: tr("预览"), symbol: "eye", job: .preview)]
        let kind: Content.Kind
        switch item.kind {
        case .image: kind = .image
        case .video: kind = .video
        case .folder: return (plain.prefix(1) + (place(of: item).map { [Row(id: "search", title: tr("在这里搜索"), symbol: "magnifyingglass", job: .search($0))] } ?? []) + plain.dropFirst(), nil)
        case .other: return (plain, nil)
        }
        switch ExternalEntry.answer(for: kind, from: .intake, in: center) {
        case .ready(let actions):
            let reveal = item.kind == .video ? [Row(id: "reveal", title: tr("在访达中显示"), symbol: "folder", job: .reveal)] : []
            return (actions.map { Row(id: $0.id.rawValue, title: $0.entryTitles[.intake] ?? $0.title, symbol: $0.symbol, job: .start($0)) } + reveal, nil)
        // 恢复模式下开了也不运行。
        case .closed(let id) where !access.isRecovering(): return ([], Gap(text: tr("\(title(of: id).spaced)未开启"), component: id))
        case .closed, .none: return (plain, plain.isEmpty ? Gap(text: tr("没有能用的功能"), component: nil) : nil)
        }
    }
    /// 不是文件夹，或文件来源关着，是 nil。
    private func place(of item: IntakeItem) -> SearchToken? { item.kind == .folder ? item.file.flatMap { try? ExternalEntry.place(of: $0.url, in: center) } : nil }
    private func title(of id: ComponentID) -> String {
        let component = center.catalog.component(id)
        // 公共部分没有自己的开关，说的是整个功能。
        return (component?.isShared == true ? center.catalog.plugin(of: id).flatMap(center.catalog.plugin)?.title : component?.title) ?? id.rawValue
    }

    // MARK: 选与做

    func select(_ id: String) { if rows.contains(where: { $0.id == id }) { selection = id; onChange() } }
    func move(_ step: Int) {
        guard !rows.isEmpty else { return }
        let index = rows.firstIndex { $0.id == selection }.map { min(max($0 + step, 0), rows.count - 1) } ?? 0
        select(rows[index].id)
        AccessibilityNotification.Announcement(rows[index].title).post()
    }
    /// 回车，或点了面板上的那个按钮。返回 false 即没有可做的。
    @discardableResult func execute() -> Bool {
        guard !isRunning else { return true }
        switch stage {
        case .failed(let failure) where failure.offersPick: Task { await pick() }
        case .item(let item):
            if let row = selected { run(row, on: item) } else if let id = gap?.component { enable(id) } else { return false }
        default: return false
        }
        return true
    }
    func enable(_ id: ComponentID) {
        guard !isRunning else { return }
        isRunning = true; problem = nil
        let mine = round
        task = Task { [weak self, access] in
            await access.enable(id)
            guard let self, mine == round else { return }
            isRunning = false
            refresh()
        }
    }
    private func run(_ row: Row, on item: IntakeItem) {
        if case .search(let place) = row.job { clear(); return onSearch(place) }
        isRunning = true; problem = nil
        onChange()
        let mine = round
        task = Task { [weak self] in
            var failure: ActionError?
            do throws(ActionError) { try await self?.perform(row.job, on: item, round: mine) } catch { failure = error }
            guard let self, mine == round else { return }
            isRunning = false
            guard let failure else { return onFinish() }
            if failure != .cancelled {
                let place: ComponentID? = if case .component(let id) = FailureNotice.destination(for: failure, in: center.catalog), !access.isRecovering() { id } else { nil }
                let text = FailureNotice.text(for: failure, in: center.catalog)
                problem = Gap(text: text, component: place)
                AccessibilityNotification.Announcement(text).post()
            }
            rebuild()
            onChange()
        }
    }
    private func perform(_ job: Row.Job, on item: IntakeItem, round mine: Int) async throws(ActionError) {
        switch job {
        case .start(let action):
            let kind: Content.Kind = item.kind == .video ? .video : item.file != nil && action.accepts.contains(.file) ? .file : .image
            // 先问一遍：能当场知道的原因写在面板里，不让路由弹窗。
            if let reason = center.availability(of: action.id, kind: kind, from: .intake) { throw reason }
            let input: Content = switch (kind, item.origin) {
            case (.video, .file(let file)): .video(file)
            case (.file, .file(let file)): .file(file)
            case (_, let origin): .image(try await load(origin))
            }
            defer { input.release() }   // 路由已给接收方另记了一份
            guard mine == round else { throw .cancelled }
            if case .image = input, let reason = center.availability(of: action.id, kind: kind, from: .intake) { throw reason }   // 解图期间可能关了
            try center.start(Invocation(action: action.id, source: .intake, input: input))
        case .open: try await files().open(url(item))
        case .preview: try files().preview(url(item))
        case .reveal: try files().reveal([url(item)])
        case .search: break   // `run` 当场就做了
        }
    }
    private func load(_ origin: IntakeItem.Origin) async throws(ActionError) -> ImageRef {
        switch origin {
        case .file(let file):
            guard let images = access.images() else { throw .missing(Capability.imageFiles.id) }
            return try await images.load(file)
        case .data(let data):
            return try await owner.run(tr("读取图片"), work: { [owner] in try ImageDecoding.decode(data, owner: owner) }, commit: { $0 })
        }
    }
    private func files() throws(ActionError) -> any FileAccess { if let files = access.files() { files } else { throw .missing(Capability.files.id) } }
    private func url(_ item: IntakeItem) throws(ActionError) -> URL { if let file = item.file { file.url } else { throw .stale } }

    /// 焦点不在任何控件上，旁白不会自己读出换上来的内容。
    private func announce() {
        let text: String? = switch stage {
        case .item(let item): spoken([item.name, item.detail, gap?.text ?? selected?.title].compactMap(\.self))
        case .failed(let failure): failure.text
        default: nil
        }
        if let text { AccessibilityNotification.Announcement(text).post() }
    }
}
