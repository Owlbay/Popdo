import AppKit
import Contracts
import Look
import Synchronization
import Words

/// 拼好的一张：给它一扇窗，复制、保存、交给别的工具或不要。没有保存也没有复制过就算没处理完。
@MainActor final class LongResult: DoneCommands {
    struct Services { let owner: Owner, files: any FileAccess, prompts: any Prompts, workload: any Workload, clipboard: any Clipboard, handoff: (any ActionHandoff)? }
    /// 正式的窗口；测试换成不显示的。
    static var makeWindow: @MainActor (DoneView, any DoneCommands) -> any DonePresenting = { DoneWindow($0, commands: $1) }

    let picture: LongPicture, source: ContentSource
    private(set) var savedURL: URL?, isCopied = false
    private let startedAt: Date, services: Services, onClose: (LongResult) -> Void
    private(set) var view: DoneView?, window: (any DonePresenting)?
    private var saving: Task<Result<Void, ActionError>, Never>?, copying: Task<Void, Never>?, handing: Task<Void, Never>?, drawing: Task<Void, Never>?
    /// 「截图收场」每个结果只通知一次。
    private var isAnnounced = false, announcing: Task<Void, Never>?
    /// 正开着的询问；同时只有一个。
    private var asking: Task<Void, Never>?, fading: Task<Void, Never>?, closing: Task<Void, Never>?, watch: Subscription?
    var isClosed: Bool { closing != nil }
    var isUnsaved: Bool { savedURL == nil && !isCopied && !isClosed }
    /// 只有一张时才能复制、编辑、钉住、OCR：那几处都按单张图处理，单张上限是规格定的。
    private var isSingle: Bool { picture.parts.count == 1 }

    init(_ picture: LongPicture, _ source: ContentSource, startedAt: Date, _ services: Services, onClose: @escaping (LongResult) -> Void) {
        self.picture = picture; self.source = source; self.startedAt = startedAt; self.services = services; self.onClose = onClose
    }

    // MARK: 窗口

    func show() {
        guard !isClosed else { return }
        if window == nil {
            let view = DoneView(picture, owner: services.owner, note: isSingle ? nil : tr("超过单张上限，只能分段保存"))
            self.view = view
            watch = services.handoff?.changes.observe { [weak self] in self?.arrange() }
            arrange()
            window = Self.makeWindow(view, self)
            drawing = Task { [picture] in
                // 概览至多 120 点宽、一扇窗高，再大也看不出来。
                let width = max(1, min(240, 2400 * picture.width / picture.height))
                _ = try? await services.owner.run(tr("长图概览"), work: { try picture.thumbnail(width: width) }) { image in view.overview.thumbnail = image; view.page.thumbnail = image }
            }
        }
        window?.show()
    }
    private var offered: [ActionID]?
    private func arrange() {
        // 截图自己的排在前面，照画板的次序：编辑、钉住、OCR。
        let found = isSingle ? services.handoff?.actions(at: .resultPanel, for: .image, target: nil) ?? [] : [], others = found.filter(Self.isOwn) + found.filter { !Self.isOwn($0) }
        guard others.map(\.id) != offered else { return }   // 不相干的变化不重建，免得丢了键盘焦点
        offered = others.map(\.id)
        guard isSingle else { view?.buttons = [FloatingBarButton(tr("分段保存…"), key: "⌘S") { [weak self] in self?.save() }]; return }
        view?.buttons = others.map { action in FloatingBarButton(action.entryTitles[.resultPanel] ?? action.title, symbol: action.symbol) { [weak self] in self?.handOff(action) } }
            + [FloatingBarButton(tr("保存"), symbol: "square.and.arrow.down", key: "⌘S") { [weak self] in self?.save() }, FloatingBarButton(tr("复制"), key: "⌘C") { [weak self] in self?.copyImage() }]
    }
    private static func isOwn(_ action: ActionDescriptor) -> Bool { action.id.rawValue.hasPrefix("capture.") }
    private func say(_ content: StatusStrip.Content?, fades: Bool = false) {
        fading?.cancel()
        view?.toast = content
        fading = fades ? Task { if (try? await Task.sleep(for: .seconds(1.5))) != nil { view?.toast = nil } } : nil
    }

    // MARK: 复制与交接

    /// 复制与交接要的是一整张图，这时它整张在内存里；用完就放。
    private func compose() async throws(ActionError) -> ImageRef {
        try await services.owner.run(tr("合成长截图"), work: { [picture, owner = services.owner] in try picture.image(0..<picture.height, for: owner) }) { $0 }
    }
    func copyImage() {
        guard isSingle, copying == nil, !isClosed else { return }
        copying = Task {
            do throws(ActionError) {
                let image = try await compose()
                defer { image.release() }
                try await services.clipboard.write(.image(image))
                isCopied = true
                announce(image)
                say(.init(.done, tr("已复制")), fades: true)
            } catch { fail(tr("没有复制"), error) }
            copying = nil
        }
    }
    private func announce(_ image: ImageRef) {
        guard !isAnnounced else { return }
        isAnnounced = true
        services.handoff?.announceCaptured(image, from: services.owner)
    }
    /// 保存是分条写盘的，手里没有整张。有人要才另外合成一张，保存不等它。
    private func announceSaved() {
        guard !isAnnounced, announcing == nil, services.handoff?.actions(at: .captured, for: .image, target: nil).isEmpty == false else { return }
        announcing = Task {
            if let image = try? await compose() { announce(image); image.release() }
            announcing = nil
        }
    }
    private func handOff(_ action: ActionDescriptor) {
        // 合成一张要几十到几百 MiB，等久了多半会再点：同时只交一次。
        guard let handoff = services.handoff, handing == nil, !isClosed else { return }
        say(nil)
        let busy = tr("正在准备「\(action.title)」"), waiting = ScrollRun.later { [weak self] in self?.say(.init(.busy, busy)) }
        handing = Task {
            var failure: ActionError?
            do throws(ActionError) {
                let image = try await compose()
                defer { image.release() }
                try await handoff.perform(action.id, at: .resultPanel, input: .image(image), version: source.current, target: nil).release()
            } catch { failure = error }
            waiting.cancel()
            if view?.toast?.text == busy { say(nil) }   // 其间可能换成了保存的那一句
            if let failure { fail(tr("没有完成「\(action.title)」"), failure) }
            handing = nil
        }
    }
    private func fail(_ what: String, _ error: ActionError) {
        guard !isClosed else { return }
        let why: String
        switch error {
        case .cancelled, .failed(.told, _): return
        case .failed(_, let text), .needsSetup(let text): why = text
        case .busy: why = tr("先结束正在进行的任务")
        case .disabled, .missing: why = tr("功能未开启")
        case .needsPermission: why = tr("缺少权限")
        default: why = tr("现在不能这样做")
        }
        say(.init(.failure, tr("\(what)：\(why)"), buttons: [.init(tr("收起"), symbol: "xmark") { [weak self] in self?.say(nil) }]))
    }

    // MARK: 存

    func save() { Task { try? await saveNow() } }   // 失败当场问过了
    /// 已经在存就等那一次。取消抛 `.cancelled`，内容不变。
    func saveNow() async throws(ActionError) {
        if isClosed { throw .stale }
        if let saving { return try await saving.value.get() }
        show()
        let task = Task { await write() }
        saving = task
        let result = await withTaskCancellationHandler { await task.value } onCancel: { task.cancel() }
        saving = nil
        try result.get()
    }
    private func write() async -> Result<Void, ActionError> {
        let parts = picture.parts
        if !isSingle {
            let answer = await services.prompts.ask(Question(title: tr("分成 \(parts.count) 张保存？"), detail: tr("高 \(String(picture.height)) 像素，单张最高 \(String(ScrollLimits.maxPart))。"),
                                                             buttons: [.init(id: "cancel", title: tr("取消"), role: .cancel), .init(id: "save", title: tr("分段保存…"), role: .primary)]))
            guard answer.button == "save" else { return .failure(.cancelled) }
        }
        while true {
            let folder = Place()
            do throws(ActionError) {
                let saved = isSingle ? [try await saveOne(folder)] : try await saveParts(parts, folder)
                savedURL = saved[0]
                say(.init(.done, tr("已保存"), buttons: [.init(tr("在访达中显示"), isPrimary: false) { [files = services.files] in files.reveal(saved) }]))
                if isSingle { announceSaved() }
                return .success(())
            } catch {
                say(nil)
                guard case .failed(let code, let text) = error, services.owner.isActive, !Task.isCancelled else { return .failure(error) }
                // 分块读不出来、内存不足：换到哪里都没用，照实说。
                if folder.isOurs { fail(tr("没有保存"), error); return .failure(.failed(.told, text)) }
                // 有没有文件夹名、是不是空间不足，四种各一整句。
                let detail = if let place = folder.name {
                    code == .diskFull ? tr("「\(place)」空间不足，长图还在。") : tr("「\(place)」存不进去，长图还在。")
                } else {
                    code == .diskFull ? tr("空间不足，长图还在。") : tr("\(text)，长图还在。")
                }
                let answer = await services.prompts.ask(Question(title: tr("没有保存"), detail: detail, icon: .init("exclamationmark.triangle", tone: .failure),
                                                                 buttons: [.init(id: "cancel", title: tr("取消"), role: .cancel), .init(id: "again", title: tr("换个位置…"), role: .primary)]))
                if answer.button != "again" || Task.isCancelled { return .failure(.failed(.told, text)) }
            }
        }
    }
    /// 选了哪个文件夹，以及没存成是不是它的缘故。面板只告诉写入的一方，出错时才说得出名字；经过面板之后，别处的错也只剩一句话，所以在写的当场记下。
    private final class Place: Sendable {
        private let url = Mutex<URL?>(nil), ours = Mutex(false)
        func note(_ folder: URL) { url.withLock { $0 = folder } }
        var name: String? { url.withLock { $0 }.map { FileManager.default.displayName(atPath: $0.path) } }
        /// 写的时候出了自己的错，不是文件夹写不进。
        var isOurs: Bool { ours.withLock { $0 } }
        func blameUs() { ours.withLock { $0 = true } }
    }
    private func saveOne(_ folder: Place) async throws(ActionError) -> URL {
        try await services.files.save(suggestedName: "\(name).png", type: "public.png", onChosen: { [weak self] in self?.say(.init(.busy, tr("正在保存"))) }) { [picture, workload = services.workload] url in
            folder.note(url.deletingLastPathComponent())
            try await Self.encode(picture, 0..<picture.height, to: url, folder, workload)
        }.url
    }
    private nonisolated static func encode(_ picture: LongPicture, _ rows: Range<Int>, to url: URL, _ folder: Place, _ workload: any Workload) async throws {
        try await workload.ensureSpace(Int64(rows.count * picture.width * 3), at: url.deletingLastPathComponent())
        // 写文件失败抛的是系统的错；`ActionError` 只来自读分块、内存与编码。
        do { try LongPNG.write(picture, rows, to: url) } catch let error as ActionError { folder.blameUs(); throw error }
    }
    /// 选一个文件夹，几张一起存。全部写好才改成正式的名字；中途取消或失败，这一次写的都不留。
    private func saveParts(_ parts: [Range<Int>], _ folder: Place) async throws(ActionError) -> [URL] {
        let place = try await services.files.pick(FilePick(kind: .folder)).url
        folder.note(place)
        say(.init(.busy, tr("正在保存")))
        let drafts = parts.map { _ in place.appending(path: ".Popdo-\(UUID().uuidString).partial") }
        defer { drafts.forEach { try? FileManager.default.removeItem(at: $0) } }   // 改好名的已经不在，这里只清没用上的
        return try await services.owner.run(tr("保存图片"), work: { [picture, workload = services.workload] in
            do { for (rows, draft) in zip(parts, drafts) { try await Self.encode(picture, rows, to: draft, folder, workload) } } catch { throw Self.explain(error) }
        }, commit: { [name] () -> Result<[URL], ActionError> in
            // 没有系统的重名确认，所以从不覆盖：有一张重名就整批换个名字。
            let names = sequence(first: 1) { $0 + 1 }.lazy.map { turn in parts.indices.map { place.appending(path: "\(name)\(turn > 1 ? " \(turn)" : "") (\($0 + 1)).png") } }
            let finals = names.first { $0.allSatisfy { !FileManager.default.fileExists(atPath: $0.path) } }!
            var done: [URL] = []
            do { for (draft, final) in zip(drafts, finals) { try FileManager.default.moveItem(at: draft, to: final); done.append(final) } } catch {
                done.forEach { try? FileManager.default.removeItem(at: $0) }
                return .failure(Self.explain(error))
            }
            return .success(done)
        }).get()
    }
    private nonisolated static func explain(_ error: any Error) -> ActionError {
        if let error = error as? ActionError { return error }
        if error is CancellationError { return .cancelled }
        let chain = sequence(first: error as NSError) { $0.userInfo[NSUnderlyingErrorKey] as? NSError }.prefix(5)
        let isFull = chain.contains { $0.domain == NSPOSIXErrorDomain && [Int(ENOSPC), Int(EDQUOT)].contains($0.code) || $0.domain == NSCocoaErrorDomain && $0.code == CocoaError.fileWriteOutOfSpace.rawValue }
        return isFull ? .failed(.diskFull, tr("磁盘空间不足")) : .failed(.file, tr("没有存成"))
    }
    /// 「长截图 12-24 09.41」。冒号在访达里不能用。
    var name: String {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX"); format.dateFormat = "MM-dd HH.mm"
        return tr("长截图 \(format.string(from: startedAt))")
    }

    // MARK: 问

    /// 自己停下的：先说清为什么停、保住了多少。
    func tell(_ ended: Ended) {
        ask(Question(title: ended.title, detail: ended.detail, buttons: [.init(id: "discard", title: tr("放弃"), role: .destructive), .init(id: "open", title: tr("查看"), role: .primary, isEscape: true)])) { [weak self] in
            if $0 == "discard" { await self?.discard() } else { self?.show() }
        }
    }
    func requestClose() {
        guard saving == nil else { return }   // 存完再关
        guard isUnsaved else { Task { await discard() }; return }
        ask(Question(title: tr("保存这张长截图？"), detail: tr("不保存就会丢失。"),
                     buttons: [.init(id: "discard", title: tr("不保存"), role: .destructive), .init(id: "cancel", title: tr("取消"), role: .cancel), .init(id: "save", title: tr("保存…"), role: .primary)])) { [weak self] in
            if $0 == "discard" { await self?.discard() }
            guard $0 == "save", let self, (try? await saveNow()) != nil else { return }
            await discard()
        }
    }
    private func ask(_ question: Question, then: @escaping @MainActor (String) async -> Void) {
        guard asking == nil, !isClosed else { return }
        asking = Task {
            let answer = await services.prompts.ask(question).button
            guard services.owner.isActive, !isClosed else { return }   // 停用时按「取消」返回，那不是用户的意思
            asking = nil
            await then(answer)
        }
    }

    // MARK: 结束

    /// 关窗并删掉暂存的分块。存走的、复制的、交出去的都是独立的一份，不受影响。可以重复调用。
    func discard() async {
        if closing == nil {
            let page = view?.page
            closing = Task {
                _ = await saving?.value
                await copying?.value; await drawing?.value
                await handing?.value; await announcing?.value   // 存完就关的，等合成好交出去再删分块
                await page?.close()
                picture.release()
                onClose(self)
            }
            asking?.cancel(); saving?.cancel(); copying?.cancel(); fading?.cancel()
            watch = nil
            window?.close()
            window = nil; view = nil
            source.close()
        }
        if !services.owner.isActive { handing?.cancel(); announcing?.cancel() }   // 停用时不等对方做完
        await closing?.value
    }
}
