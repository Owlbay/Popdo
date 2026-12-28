import Contracts
import CoreGraphics
import Foundation
import ImageIO
import Words

/// 拖放架：截图收场后把缩略图留在屏幕边上，随后拖到别处。只有一个，图只在内存里，退出或关闭即清。
/// 这里管有哪些图、展开还是收起、在哪块屏；样子归 `ShelfPresenting`。
@MainActor public final class ShelfComponent: Component {
    nonisolated static let add: ActionID = "capture.shelf.add", toggle: ActionID = "capture.shelf.toggle", focus: ActionID = "capture.shelf.focus"
    nonisolated static let clear: ActionID = "capture.shelf.clear", sweep: ActionID = "capture.shelf.sweep"
    public nonisolated static let manifest = ComponentManifest(
        id: "capture.shelf", title: name("拖放架"), summary: tr("截图后把缩略图留在屏幕边上，方便拖到别处。退出 Popdo 即清空"), enabledByDefault: false,
        actions: [
            ActionDescriptor(id: add, title: name("放上拖放架"), aliases: synonyms("暂存架、截图架、晾衣架、晾衣绳"), symbol: "tray.and.arrow.down", accepts: [.image],
                             entries: [.captured, .selectionToolbar, .editorToolbar, .pinMenu, .resultPanel, .intake], placement: .init(.primary, 75), failureTitle: tr("没有放上拖放架")),
            ActionDescriptor(id: toggle, title: name("显示或隐藏拖放架"), aliases: synonyms("暂存架、截图架、晾衣架、晾衣绳"), symbol: "tray", role: .whileLive, placement: .init(.more, 76)),
            // 架子从不主动拿键盘，没有它，只用键盘或旁白的人够不到（HST-07）。
            ActionDescriptor(id: focus, title: name("用键盘操作拖放架"), symbol: "keyboard", role: .whileLive, placement: .init(.more, 77)),
            ActionDescriptor(id: clear, title: name("清空拖放架"), symbol: "trash", role: .whileLive, placement: .init(.more, 78)),
            ActionDescriptor(id: sweep, title: tr("清理拖放架的临时图片"), symbol: "trash", entries: [.resume]),
            // 键盘在架子上时才有的键，见 `ShelfKey`。
            .fixedKey("capture.shelf.key.up", tr("选择"), in: .shelf, KeyCombo(126), group: "select"),
            .fixedKey("capture.shelf.key.down", tr("选择"), in: .shelf, KeyCombo(125), group: "select"),
            .fixedKey("capture.shelf.key.left", tr("选择"), in: .shelf, KeyCombo(123), group: "select"),
            .fixedKey("capture.shelf.key.right", tr("选择"), in: .shelf, KeyCombo(124), group: "select"),
            .fixedKey("capture.shelf.key.copy", tr("复制"), in: .shelf, KeyCombo(8, .command), group: "copy"),
            .fixedKey("capture.shelf.key.return", tr("复制"), in: .shelf, KeyCombo(36), group: "copy"),
            .fixedKey("capture.shelf.key.save", tr("保存"), in: .shelf, KeyCombo(1, .command)),
            .fixedKey("capture.shelf.key.remove", tr("移除"), in: .shelf, KeyCombo(51)),
            .fixedKey("capture.shelf.key.more", tr("更多"), in: .shelf, KeyCombo(40, .command)),
            .fixedKey("capture.shelf.key.leave", tr("交还键盘"), in: .shelf, KeyCombo(53)),
        ],
        optional: [Capability.handoff.id, Capability.clipboard.id, Capability.imageFiles.id, Capability.systemEvents.id, Capability.curtain.id, Capability.dataFolder.id, Capability.preferences.id],
        background: tr("架子上有图时留意锁屏和显示器变化；晾衣绳样式另外留意指针是否到了屏幕顶边。清空后即停止"), symbol: "tray", resume: sweep,
        data: [DataDeclaration(kind: .cache, title: tr("拖出时的临时图片"))], scopeTitles: [.shelf: tr("拖放架")])

    /// 最多几张；编码后合计多大；单张解码后多大。
    static let most = 20, capacity = 128 << 20, largest = 128 << 20
    /// 收起超过这么久再展开，回到最新一张。
    static let memory = Duration.seconds(30)
    /// 顶边展开的，指针离开这么久就收起。
    static let linger = Duration.milliseconds(400)

    /// 最新的在前。
    private(set) var items: [ShelfItem] = []
    private(set) var isExpanded = false
    private(set) var settings: ShelfSettings
    var environment = ShelfEnvironment.system

    let owner: Owner
    let clipboard: (any Clipboard)?, imageFiles: (any ImageFiles)?, handoff: (any ActionHandoff)?
    private let curtain: Curtain?, events: (any SystemEvents)?, preferences: (any Preferences)?, folder: (any DataFolder)?
    private lazy var files = ShelfFiles(owner: owner, folder: folder, environment: environment)
    private(set) lazy var acts = ShelfActs(self)
    private var presenter: (any ShelfPresenting)?
    private let toast = ShelfToast()
    private var watches: [Subscription] = []
    private var screen = ShelfScreen(id: 0, scale: 1, frame: .zero, visible: .zero)
    private var isLocked = false
    /// 是指针停在屏幕顶边才展开的。用户另外要它展开、来了新图，就照平时那样计时。
    private var isPeeking = false { didSet { if isPeeking != oldValue { countdown = nil } } }
    /// 正开着询问窗或保存面板，架子要排在它后面。
    private var ceiling: Int? { didSet { if ceiling != oldValue, presenter != nil { refresh(.layout) } } }
    /// 用户正在用着架子的几种情形，有一种就不计时。
    enum Use: Hashable { case pointer, drag, menu, keyboard }
    private var uses: Set<Use> = []
    private var countdown: Subscription?, collapsedAt: Duration?
    private var encoding: (item: ShelfItem, task: Task<Void, Never>)?
    private var count = 0, stamp = (text: "", uses: 0)

    public init(context: ComponentContext) throws(ActionError) {
        owner = context.owner
        clipboard = try? context.service(.clipboard); imageFiles = try? context.service(.imageFiles); handoff = try? context.service(.handoff)
        curtain = try? context.service(.curtain); events = try? context.service(.systemEvents)
        preferences = try? context.service(.preferences); folder = try? context.service(.dataFolder)
        settings = .load(from: preferences)
    }
    /// 平时不为清理创建实例：上次没正常退出、真留下了东西才来。
    public static func wantsResume(_ probe: ResumeProbe) -> Bool { probe.folder(.cache).map { !ShelfFiles.children(of: $0).isEmpty } ?? false }

    // MARK: 动作

    public func perform(_ call: Invocation) async throws(ActionError) -> Content {
        switch call.action {
        case Self.add:
            guard case .image(let image) = call.input else { throw .notAccepted }
            let isAutomatic = call.source == .captured
            do throws(ActionError) { try await add(image, on: home(of: call.target), isAutomatic: isAutomatic) } catch {
                image.release()
                // 图已经在剪贴板或文件里，没放上也不打扰。
                if !isAutomatic { throw error }
            }
        case Self.toggle:
            guard !items.isEmpty else { throw .stale }
            if isExpanded { collapse() } else { expand(on: pointed) }
        case Self.focus:
            guard !items.isEmpty else { throw .stale }
            if !isExpanded { expand(on: pointed) } else if isPeeking { expand() }
            presenter?.focus()
        case Self.clear: removeAll()
        case Self.sweep: try files.sweep()
        default: throw .notAccepted
        }
        return .empty
    }
    public func availability(of action: ActionID) -> ActionError? {
        [Self.toggle, Self.focus, Self.clear].contains(action) && items.isEmpty ? .stale : nil
    }
    public var holdings: [Holding] {
        items.isEmpty ? [] : [Holding(title: tr("拖放架"), symbol: "tray", count: items.count, action: Self.toggle, more: [Self.clear])]
    }

    // MARK: 上架

    private func add(_ image: ImageRef, on home: ShelfScreen?, isAutomatic: Bool) async throws(ActionError) {
        // 缩略图谁先画完不一定，先后按到达的次序。
        count += 1
        let order = count, date = environment.date()
        if renew(image, order, on: home, isAutomatic: isAutomatic) { return }
        guard image.width * image.height * 4 <= Self.largest else { throw .failed(.image, tr("图太大，放不上拖放架")) }
        try await owner.run(tr("拖放架的缩略图"), work: { try ShelfThumbnail(image) }) { thumbnail in
            if renew(image, order, on: home, isAutomatic: isAutomatic) { return }   // 等的时候同一张又来过
            let item = ShelfItem(image, thumbnail, order: order, arrivedAt: date, fileName: nextFileName(date), owner: owner)
            insert(item)
            let evicted = trim()
            if let home { screen = home }
            if !isLocked, !isAutomatic || settings.style.opensOnArrival { isExpanded = true }
            isPeeking = false; countdown = nil   // 重新计时
            watch()
            refresh(.arrived(item, isAutomatic: isAutomatic))
            if evicted > 0 { refresh(.evicted(evicted)) }
            handoff?.changes.send()
            encodeNext()
        }
    }
    /// 已经在架子上的只移到最新；主动放上的照样展开给用户看。返回是不是已经在了。
    private func renew(_ image: ImageRef, _ order: Int, on home: ShelfScreen?, isAutomatic: Bool) -> Bool {
        guard let index = items.firstIndex(where: { $0.resource == image.resource }) else { return false }
        image.release()
        let item = items.remove(at: index)
        item.order = max(item.order, order)
        insert(item)
        if !isAutomatic {
            if let home { screen = home }
            if !isLocked { isExpanded = true }
            isPeeking = false; countdown = nil
        }
        refresh(.renewed(item))
        return true
    }
    private func insert(_ item: ShelfItem) { items.insert(item, at: items.firstIndex { $0.order < item.order } ?? items.count) }
    /// 超过上限时挤掉最旧的，最新一张总留着。返回挤掉几张。
    private func trim() -> Int {
        var evicted = 0
        while items.count > 1, items.count > Self.most || items.reduce(0, { $0 + ($1.png?.count ?? 0) }) > Self.capacity, let oldest = items.popLast() {
            drop(oldest)
            evicted += 1
        }
        return evicted
    }
    /// 同一秒来的几张加序号。
    private func nextFileName(_ date: Date) -> String {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX"); format.dateFormat = "yyyy-MM-dd HH.mm.ss"
        let now = format.string(from: date)
        stamp = (now, now == stamp.text ? stamp.uses + 1 : 1)
        return tr("截图 \(now)") + (stamp.uses > 1 ? " \(stamp.uses)" : "")
    }

    /// 截图在哪块屏；没有位置、或那块屏已经不在，就是指针所在的屏。
    private func home(of target: ScreenTarget?) -> ShelfScreen? {
        let display: ScreenTarget.Display? = switch target {
        case .region(_, let display), .display(let display): display
        case .window, nil: nil
        }
        return display.flatMap { display in environment.screens().first { $0.matches(display) } } ?? pointed
    }
    private var pointed: ShelfScreen? {
        let screens = environment.screens(), pointer = environment.pointer()
        return screens.first { $0.frame.contains(pointer) } ?? screens.first
    }

    // MARK: 编码

    /// 一次一张，先来的先编。
    private func encodeNext() {
        guard encoding == nil, let item = items.last(where: { $0.image != nil && $0.failure == nil }), let image = item.image else { return }
        encoding = (item, Task { [weak self, owner] in
            let result: Result<Data, ActionError>
            do throws(ActionError) { result = .success(try await owner.run(tr("整理拖放架的图片"), work: { try image.pngData() }) { $0 }) } catch { result = .failure(error) }
            self?.finishEncoding(item, result)
        })
    }
    private func finishEncoding(_ item: ShelfItem, _ result: Result<Data, ActionError>) {
        encoding = nil
        if items.contains(where: { $0 === item }) {
            switch result {
            case .success(let data): item.keep(data, for: owner)
            case .failure(let error): item.failure = error
            }
            let evicted = trim()
            if evicted > 0 { refresh(.evicted(evicted)); handoff?.changes.send() }
        }
        encodeNext()
    }
    private func png(of item: ShelfItem) async throws(ActionError) -> Data {
        item.failure = nil
        while true {
            try owner.checkActive()
            if Task.isCancelled { throw .cancelled }
            guard items.contains(where: { $0 === item }) else { throw .stale }
            if let data = item.png { return data }
            if let failure = item.failure { throw failure }
            encodeNext()
            await encoding?.task.value
        }
    }

    // MARK: 展示者用的

    /// 拖出、「复制为文件」用的 PNG 文件；写过就给同一个。还没编码完的等它编完。
    /// 图移出抛 `.stale`；领不到数据目录抛 `.missing`。
    func file(for item: ShelfItem) async throws(ActionError) -> URL {
        let data = try await png(of: item)
        guard item.png != nil else { throw .stale }
        return try await files.file(of: item, data)
    }
    /// 能不能写临时文件，即能不能拖出。
    var canMakeFiles: Bool { folder != nil }
    /// 复制、保存、交接用的一份像素，用完由调用方 `release()`。
    func image(of item: ShelfItem) async throws(ActionError) -> ImageRef {
        guard items.contains(where: { $0 === item }) else { throw .stale }
        if let image = item.image { return try image.transferred(to: owner) }
        guard let data = item.png else { throw .stale }
        let scale = item.scale, owner = owner
        return try await owner.run(tr("读取拖放架的图片"), work: {
            guard let source = CGImageSourceCreateWithData(data as CFData, nil), let picture = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCache: false] as CFDictionary)
            else { throw ActionError.failed(.image, tr("图片读不出来")) }
            return try ImageRef(copying: picture, scale: scale, owner: owner)
        }) { $0 }
    }
    /// - Parameter screen: 挪到哪块屏；nil 留在原来那块。
    func expand(on screen: ShelfScreen? = nil) {
        isPeeking = false
        open(on: screen)
    }
    /// 指针停在那块屏的顶边：先展开看看，离开就收起。
    func peek(on screen: ShelfScreen) {
        guard !isExpanded, !isLocked else { return }
        isPeeking = true
        open(on: screen)
    }
    private func open(on screen: ShelfScreen?) {
        guard !items.isEmpty else { return }
        if let screen { self.screen = screen }
        if isExpanded { return refresh(.layout) }
        isExpanded = true
        refresh(.expanded(toNewest: collapsedAt.map { environment.uptime() - $0 > Self.memory } ?? true))
    }
    func collapse() {
        guard isExpanded else { return }
        isExpanded = false; isPeeking = false
        collapsedAt = environment.uptime(); uses = []
        refresh(.collapsed)
    }
    /// 指针在架子上、正在拖、菜单开着、键盘在架子上时不自动收起，都结束后从头计时。收起时全部清掉，再展开要重新报。
    func use(_ use: Use, _ isOn: Bool) {
        guard isExpanded else { return }
        if isOn { uses.insert(use) } else { uses.remove(use) }
        time()
    }
    func remove(_ item: ShelfItem) {
        guard let index = items.firstIndex(where: { $0 === item }) else { return }
        items.remove(at: index)
        drop(item)
        refresh(.removed(item)); handoff?.changes.send()
    }
    func removeAll() {
        guard !items.isEmpty else { return }
        let old = items
        items = []
        old.forEach(drop)
        refresh(.cleared); handoff?.changes.send()
    }
    /// 设置改了，立即照新的来。
    func reload() {
        let old = settings
        settings = .load(from: preferences)
        guard settings != old, !items.isEmpty else { return }
        if settings.style != old.style { presenter?.close(); presenter = nil; uses = [] }
        isPeeking = false; countdown = nil
        refresh(.layout)
    }
    /// 在那张图旁边说一句结果。它已经不在架子上时，说在屏幕下沿。
    func notify(_ text: String, isError: Bool = false, on item: ShelfItem) {
        guard owner.isActive, isVisible else { return }   // 正在截图时不能多出一扇窗
        let area = screen.visible
        toast.show(text, isError: isError, over: presenter?.spot(of: item) ?? CGRect(x: area.midX, y: area.minY + 40, width: 0, height: 0), in: area, below: ceiling, environment)
    }
    func report(_ error: ActionError, on item: ShelfItem) {
        if error != .cancelled { notify(Self.text(for: error), isError: true, on: item) }
    }
    static func text(for error: ActionError) -> String {
        switch error {
        case .failed(_, let text), .needsSetup(let text): text
        case .disabled, .missing, .notAccepted: tr("这个功能现在不可用")
        case .busy: tr("正在忙，稍后再试")
        case .needsPermission: tr("缺少权限，在「\(Permission.settingsPath)」里允许")
        case .cancelled, .stale: tr("没有完成，再试一次")
        }
    }
    private func drop(_ item: ShelfItem) {
        if encoding?.item === item { encoding?.task.cancel() }
        item.release()
        files.retire(item)
    }

    // MARK: 可见性

    /// 每次都现算，不记「之前是否可见」再恢复（同贴图）。锁屏时直接收起，所以不在这里。
    private var isVisible: Bool { curtain?.isDrawn != true }
    private func refresh(_ change: ShelfChange) {
        // 那块屏断开了就去主屏；一块都没有时先不动。
        let screens = environment.screens()
        if let now = screens.first(where: { $0.id == screen.id }) ?? screens.first { screen = now }
        if items.isEmpty { isExpanded = false } else if presenter == nil { presenter = environment.makePresenter(settings.style, self) }
        presenter?.update(ShelfScene(items: items, isExpanded: isExpanded, isVisible: isVisible, screen: screen, settings: settings, ceiling: ceiling, isPeeking: isPeeking), change)
        if !isVisible { toast.dismiss() }   // 截图画面里不能有它
        if let words = change.spoken { environment.hands.say(words) }
        if items.isEmpty {
            presenter?.close(); presenter = nil
            watches = []; uses = []; collapsedAt = nil; isLocked = false; isPeeking = false; ceiling = nil
        }
        time()
    }
    /// 展开着、看得见、没在用，才计时。
    private func time() {
        guard isExpanded, isVisible, uses.isEmpty, let delay = isPeeking ? Self.linger : settings.timeout.delay else { return countdown = nil }
        if countdown == nil { countdown = environment.after(delay) { [weak self] in self?.countdown = nil; self?.collapse() } }
    }
    /// 有图才监听，清空就撤掉。
    private func watch() {
        guard watches.isEmpty else { return }
        watches = [
            events?.observe { [weak self] event in
                guard let self else { return }
                switch event {
                case .locked: isLocked = true; collapse()
                case .unlocked: isLocked = false
                case .displaysChanged: refresh(.layout)
                case .willSleep, .didWake: break
                }
            },
            curtain?.changes.observe { [weak self] in self?.refresh(.layout) },
            environment.hands.watchDialogs { [weak self] in self?.ceiling = $0 },
        ].compactMap(\.self)
    }

    /// 正在编的那一张停不下来，但结果不要了；等它放手，账上才是零。
    public func shutdown() async throws(ActionError) {
        removeAll()
        await acts.finish()
        toast.dismiss()
        while let encoding { await encoding.task.value }
        await files.removeAll()
    }
}
extension Identifier where Tag == ScopeTag {
    /// 键盘在拖放架上时。
    static var shelf: Self { "shelf" }
}
