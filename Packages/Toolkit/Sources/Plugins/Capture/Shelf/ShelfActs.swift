import AppKit
import Contracts
import Words

/// 对一张图能做的几件事，和列出它们的那份菜单。右键、「更多」、键盘、旁白的自定义操作用的都是这一份。
/// 失败由架子自己说明。停用时取消并等它们都结束。
@MainActor final class ShelfActs {
    private weak var shelf: ShelfComponent?
    private var jobs: [UUID: Task<Void, Never>] = [:]
    /// 保存面板一次只开一个。
    private var isSaving = false
    init(_ shelf: ShelfComponent) { self.shelf = shelf }

    // MARK: 菜单

    /// 没开的组件对应的项不出现。
    func menu(for item: ShelfItem) -> [NSMenuItem] {
        guard let shelf else { return [] }
        // 菜单可能比图活得久，项里都不强留。
        func act(_ body: @escaping (ShelfActs, ShelfItem) -> Void) -> () -> Void { { [weak self, weak item] in if let self, let item { body(self, item) } } }
        var own: [NSMenuItem] = []
        if shelf.clipboard != nil {
            own.append(ShelfMenuItem(tr("复制"), symbol: "square.on.square", key: "c", run: act { $0.copy($1) }))
            if shelf.canMakeFiles { own.append(ShelfMenuItem(tr("复制为文件"), symbol: "doc.on.doc", run: act { $0.copyFile($1) })) }
        }
        if shelf.imageFiles != nil { own.append(ShelfMenuItem(tr("保存…"), symbol: "square.and.arrow.down", key: "s", isEnabled: !isSaving, run: act { $0.save($1) })) }
        let others = offers.map { offer in ShelfMenuItem(offer.title, symbol: offer.symbol, run: act { $0.hand($1, to: offer) }) }
        let remove = ShelfMenuItem(tr("移除"), symbol: "xmark", key: "\u{8}", modifiers: [], run: act { $0.shelf?.remove($1) })
        return Array([own, others, [remove]].filter { !$0.isEmpty }.joined(separator: [.separator()]))
    }
    private var offers: [ActionDescriptor] { shelf?.handoff?.actions(at: .resultPanel, for: .image, target: nil) ?? [] }

    // MARK: 动作

    func copy(_ item: ShelfItem) {
        guard let clipboard = shelf?.clipboard else { return }
        run(item, done: tr("已复制")) { image async throws(ActionError) in try await clipboard.write(.image(image)) }
    }
    /// 与拖出用的是同一个文件。
    func copyFile(_ item: ShelfItem) {
        guard let shelf, let clipboard = shelf.clipboard else { return }
        attempt(item) { () async throws(ActionError) in
            try await clipboard.write(.file(FileRef(try await shelf.file(for: item), grant: .ownExport)))
            shelf.notify(tr("已复制"), on: item)
        }
    }
    func save(_ item: ShelfItem) {
        guard let files = shelf?.imageFiles, !isSaving else { return }
        isSaving = true
        run(item, done: tr("已保存"), last: { $0.isSaving = false }) { image async throws(ActionError) in _ = try await files.save(image, suggestedName: item.fileName) }
    }
    /// 接手后由对方显示这张图的（钉住），成功后移出架子，屏幕上不留两张一样的。
    func hand(_ item: ShelfItem, to action: ActionDescriptor) {
        guard let shelf, let handoff = shelf.handoff else { return }
        run(item) { image async throws(ActionError) in
            try await handoff.perform(action.id, at: .resultPanel, input: .image(image), version: nil, target: nil).release()
            if action.replacesSource { shelf.remove(item) }
        }
    }
    /// 备好拖出用的文件。凭据结束即不要了，不再回话。
    func prepare(_ item: ShelfItem, then: @escaping (Result<URL, ActionError>) -> Void) -> Subscription {
        guard let shelf else { return Subscription() }
        let id = start {
            let result: Result<URL, ActionError>
            do throws(ActionError) { result = .success(try await shelf.file(for: item)) } catch { result = .failure(error) }
            if !Task.isCancelled { then(result) }
        }
        return Subscription { [weak self] in self?.jobs[id]?.cancel() }
    }

    private func run(_ item: ShelfItem, done: String? = nil, last: @escaping (ShelfActs) -> Void = { _ in }, _ work: @escaping @MainActor (ImageRef) async throws(ActionError) -> Void) {
        guard let shelf else { return }
        attempt(item, last: last) { () async throws(ActionError) in
            let image = try await shelf.image(of: item)
            defer { image.release() }
            try await work(image)
            if let done { shelf.notify(done, on: item) }
        }
    }
    private func attempt(_ item: ShelfItem, last: @escaping (ShelfActs) -> Void = { _ in }, _ work: @escaping @MainActor () async throws(ActionError) -> Void) {
        start { [weak self] in
            do throws(ActionError) { try await work() } catch { self?.shelf?.report(error, on: item) }
            if let self { last(self) }
        }
    }
    @discardableResult private func start(_ work: @escaping @MainActor () async -> Void) -> UUID {
        let id = UUID()
        jobs[id] = Task { [weak self] in
            await work()
            self?.jobs[id] = nil
        }
        return id
    }
    func finish() async {
        jobs.values.forEach { $0.cancel() }
        while let job = jobs.first { await job.value.value; jobs[job.key] = nil }
    }
}

/// 带闭包的菜单项。
final class ShelfMenuItem: NSMenuItem {
    let run: () -> Void
    init(_ title: String, symbol: String, key: String = "", modifiers: NSEvent.ModifierFlags = .command, isEnabled: Bool = true, run: @escaping () -> Void) {
        self.run = run
        super.init(title: title, action: #selector(choose), keyEquivalent: key)
        keyEquivalentModifierMask = modifiers
        target = self
        self.isEnabled = isEnabled
        image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        if #available(macOS 27, *) { preferredImageVisibility = .visible }   // 不写的话系统默认藏起菜单图标
    }
    @available(*, unavailable) required init(coder: NSCoder) { fatalError() }
    @objc private func choose() { run() }
}
