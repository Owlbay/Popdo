import AppKit
import Contracts

/// 贴图：每张一扇浮窗，各自持有自己的内容，来源关掉或停用都不受影响（PIN-01）。
public final class PinComponent: Component {
    public nonisolated static let manifest = ComponentManifest(
        id: "capture.pin", title: "贴图", summary: "把图片或文字钉在最前", enabledByDefault: true,
        actions: [
            ActionDescriptor(id: "capture.pin.pin", title: "钉住", aliases: ["贴图", "图钉", "钉图", "置顶"], symbol: "pin",
                             accepts: [.image, .text, .lines],
                             entries: [.selectionToolbar, .editorToolbar, .intake], placement: .init(.primary, 70)),
            ActionDescriptor(id: "capture.pin.fromClipboard", title: "从剪贴板钉住", aliases: ["贴图", "图钉", "钉图", "置顶", "钉住剪贴板"], symbol: "pin",
                             requires: [Capability.clipboard.id], effects: [.readsClipboard], placement: .init(.more, 70)),
            ActionDescriptor(id: "capture.pin.hideAll", title: "隐藏全部贴图", aliases: ["隐藏图钉"], symbol: "eye.slash", role: .whileLive, placement: .init(.more, 71)),
            ActionDescriptor(id: "capture.pin.restoreAll", title: "显示隐藏的贴图", aliases: ["恢复全部贴图", "显示贴图", "显示图钉"], symbol: "eye", role: .whileLive, placement: .init(.more, 72)),
            // 贴图从不主动拿键盘，没有它，只用键盘或旁白的人够不到贴图（HST-07）。
            ActionDescriptor(id: "capture.pin.focus", title: "用键盘操作贴图", aliases: ["选中贴图", "切换贴图"], symbol: "keyboard", role: .whileLive, placement: .init(.more, 73)),
            .fixedKey("capture.pin.key.close", "关闭", in: .pin, KeyCombo(13, .command)),
            .fixedKey("capture.pin.key.copy", "复制", in: .pin, KeyCombo(8, .command)),
        ],
        optional: [Capability.curtain.id, Capability.clipboard.id, Capability.imageFiles.id,
                   Capability.handoff.id, Capability.systemEvents.id],
        background: "有贴图时留意锁屏和显示器变化，关掉最后一张即停止", symbol: "pin")

    @MainActor package final class Pin {
        package let content: Content, panel: PinPanel
        /// 换贴图的顺序，不随前后叠放变化。
        let number: Int
        /// 停用前的询问、旁白与菜单都靠它分清是哪一张，所以带编号。
        let title: String, fileName: String
        let source = ContentSource()
        /// 用户隐藏与锁屏隐藏分开记，都只由「显示隐藏的贴图」清除（PIN-04）。
        package fileprivate(set) var hidden = false, hiddenByLock = false
        package fileprivate(set) var isSaved = false
        init(_ content: Content, panel: PinPanel, number: Int, title: String, fileName: String) {
            self.content = content; self.panel = panel; self.number = number; self.title = title; self.fileName = fileName
        }
    }
    /// 由后到前，与屏幕上的叠放一致。
    package private(set) var pins: [Pin] = []
    package var environment = PinEnvironment.system

    private let owner: Owner
    private let clipboard: (any Clipboard)?, files: (any ImageFiles)?, handoff: (any ActionHandoff)?
    private let curtain: Curtain?, events: (any SystemEvents)?
    private var watches: [Subscription] = []
    /// isAsking：还停在保存面板上，用户没有选定位置。
    private struct Job { let pin: Pin, task: Task<Void, Never>; var isAsking: Bool }
    private var jobs: [UUID: Job] = [:]
    /// 正挂着提示窗的窗口编号，以及正在进行的保存。它们在普通层级，这时贴图要让到同一层、排在后面，否则会盖住询问（PLG-03）。
    private var sheets: [Int] = [], savers = 0
    private var count = 0
    private var stamp = (text: "", uses: 0)
    /// 贴图已不在屏幕上时，它的操作失败由这里说明。
    let notice = PinToast()

    public init(context: ComponentContext) throws(ActionError) {
        owner = context.owner
        clipboard = try? context.service(.clipboard); files = try? context.service(.imageFiles)
        handoff = try? context.service(.handoff)
        curtain = try? context.service(.curtain); events = try? context.service(.systemEvents)
    }

    // MARK: 动作

    public func perform(_ call: Invocation) async throws(ActionError) -> Content {
        switch call.action {
        case "capture.pin.pin": try add(call.input, at: call.target)
        case "capture.pin.fromClipboard":
            guard let clipboard else { throw .missing(Capability.clipboard.id) }
            let content = try await clipboard.read([.image, .text])
            if Task.isCancelled || !owner.isActive { content.release(); throw .cancelled }
            try add(content, at: nil)
        case "capture.pin.hideAll": hideAll()
        case "capture.pin.restoreAll":
            for pin in pins { pin.hidden = false; pin.hiddenByLock = false; pin.panel.rescue() }
            refresh()
        case "capture.pin.focus":
            guard let pin = pins.last(where: isVisible) else { throw .stale }
            pin.panel.focus()
        default: throw .notAccepted
        }
        return .empty
    }
    public func availability(of action: ActionID) -> ActionError? {
        switch action {
        case "capture.pin.hideAll": pins.contains { !$0.hidden && !$0.hiddenByLock } ? nil : .stale
        case "capture.pin.restoreAll": pins.contains { $0.hidden || $0.hiddenByLock } ? nil : .stale
        case "capture.pin.focus": pins.contains(where: isVisible) ? nil : .stale
        default: nil
        }
    }

    public var holdings: [Holding] {
        let hidden = pins.count { $0.hidden || $0.hiddenByLock }
        return hidden == 0 ? [] : [Holding(title: "显示隐藏的贴图", symbol: "eye.slash", count: hidden, action: "capture.pin.restoreAll")]
    }

    private func add(_ content: Content, at target: ScreenTarget?) throws(ActionError) {
        do throws(ActionError) {
            try owner.checkActive()
            let (body, title) = try Self.face(of: content, number: count + 1), pointer = environment.pointer
            let panel = PinPanel(body: body, title: title, pointer: pointer)
            panel.areas = { [weak self] in self?.environment.screens().map(\.visible) ?? [] }
            panel.ceiling = { [weak self] in self?.ceiling }
            count += 1
            let pin = Pin(content, panel: panel, number: count, title: title, fileName: nextFileName())
            panel.fill = { [weak self, weak pin] in if let self, let pin { menu(for: pin) } else { [] } }
            panel.onClose = { [weak self, weak pin] in if let self, let pin { close(pin) } }
            panel.onFocus = { [weak self, weak pin] in if let self, let pin { bringForward(pin) } }
            panel.onCycle = { [weak self, weak pin] in if let self, let pin { cycle(from: pin, forward: $0) } }
            panel.place(spot(for: panel.natural, isImage: content.kind == .image, at: target))
            pins.append(pin)
            watch()
            refresh()
        } catch { content.release(); throw error }
    }
    /// 同一秒钉的几张加序号：全部保存到同一个文件夹时，后一张的默认名不能与前一张相同。
    private func nextFileName() -> String {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX"); format.dateFormat = "yyyy-MM-dd HH.mm.ss"
        let now = format.string(from: .now)
        stamp = (now, now == stamp.text ? stamp.uses + 1 : 1)
        return "贴图 \(now)" + (stamp.uses > 1 ? " \(stamp.uses)" : "")
    }
    private static func face(of content: Content, number: Int) throws(ActionError) -> (PinBoard.Body, String) {
        let rows: [TextPage.Row]
        switch content {
        case .image(let image): return (.image(PinImageView(image)), "图片贴图 \(number)（\(image.width) × \(image.height)）")
        case .text(let text):
            rows = text.trimmingCharacters(in: .newlines).split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).map { .init(text: String($0)) }
        case .lines(let lines): rows = lines.map { .init(text: $0.text, translation: $0.translation) }
        default: throw .notAccepted
        }
        guard let first = rows.lazy.map({ $0.text.trimmingCharacters(in: .whitespaces) }).first(where: { !$0.isEmpty })
        else { throw .failed(.internalError, "没有可以钉住的文字") }
        let kind = rows.contains { $0.translation != nil } ? "双语贴图" : "文字贴图"
        return (.text(PinTextView(rows)), "\(kind) \(number)（\(first.prefix(12))\(first.count > 12 ? "…" : "")）")
    }
    /// 有截图位置就贴在原处，否则放在指针所在的屏幕上、已有贴图旁边。
    private func spot(for natural: CGSize, isImage: Bool, at target: ScreenTarget?) -> CGRect {
        let screens = environment.screens(), pointer = environment.pointer()
        let (display, region): (ScreenTarget.Display?, CGRect?) = switch target {
        case .region(let region, let display): (display, region)
        case .display(let display): (display, nil)
        case .window, nil: (nil, nil)
        }
        // 位置只是提示：那块屏已经不在就按没有处理。
        let named = display.flatMap { display in screens.first { $0.matches(display) } }
        guard let screen = named ?? screens.first(where: { $0.frame.contains(pointer) }) ?? screens.first else { return CGRect(origin: .zero, size: natural) }
        func fitted(_ limit: CGSize) -> CGSize {
            // 图片太大先等比缩小，免得一出来就盖住整块屏；文字则限制高度，其余滚动查看。
            isImage ? natural.scaled(PinLayout.fit(natural, within: limit)) : CGSize(width: min(natural.width, limit.width), height: min(natural.height, limit.height * 0.75))
        }
        if let region, named != nil {
            let place = PinLayout.frame(of: region, on: screen), size = fitted(screen.visible.size)
            return PinLayout.clamp(CGRect(x: place.minX, y: place.maxY - size.height, width: size.width, height: size.height), in: screen.visible)
        }
        let others = pins.filter { isVisible($0) && screen.frame.intersects($0.panel.frame) }.map(\.panel.frame)
        return PinLayout.place(fitted(screen.visible.size.scaled(0.8)), in: screen.visible, beside: others)
    }

    // MARK: 可见性与前后

    /// 每次都现算，不记「之前是否可见」再恢复：截屏收尾因此不会盖掉用户期间的隐藏、关闭或锁屏（CAP-01）。
    package func isVisible(_ pin: Pin) -> Bool { !pin.hidden && !pin.hiddenByLock && curtain?.isDrawn != true }
    private func refresh() {
        let level: NSWindow.Level = sheets.isEmpty && savers == 0 ? .floating : .normal
        for pin in pins {
            if pin.panel.level != level { pin.panel.level = level }
            if isVisible(pin) != pin.panel.isVisible { isVisible(pin) ? pin.panel.show() : pin.panel.hide() }
        }
    }
    /// 贴图要排在它后面：挂着提示窗的窗口，或正开着的保存面板；有几扇时取最靠后的。
    private var ceiling: Int? {
        let panels = savers == 0 ? [] : NSApp.windows.filter { $0 is NSSavePanel && $0.isVisible }.map(\.windowNumber), all = sheets + panels
        if all.isEmpty { return nil }
        return NSWindow.windowNumbers(options: [])?.lazy.map(\.intValue).last(where: all.contains) ?? all.last
    }
    private func hideAll() { pins.forEach { $0.hidden = true }; refresh() }
    private func bringForward(_ pin: Pin) {
        guard let index = pins.firstIndex(where: { $0 === pin }) else { return }
        pins.append(pins.remove(at: index))
    }
    private func cycle(from pin: Pin, forward: Bool) {
        let shown = pins.filter(isVisible).sorted { $0.number < $1.number }
        guard let index = shown.firstIndex(where: { $0 === pin }) else { return }
        shown[(index + (forward ? 1 : shown.count - 1)) % shown.count].panel.focus()
    }

    /// 有贴图才监听，最后一张关闭就撤掉。
    private func watch() {
        guard watches.isEmpty else { return }
        sheets = NSApp.windows.filter { $0.attachedSheet != nil }.map(\.windowNumber)   // 第一张贴图可能正是在询问期间钉上的
        watches = [
            events?.observe { [weak self] event in
                guard let self else { return }
                switch event {
                case .locked: pins.forEach { $0.hiddenByLock = true }; refresh()
                case .displaysChanged: pins.forEach { $0.panel.rescue(share: 0.5) }
                case .unlocked, .willSleep, .didWake: break
                }
            },
            curtain?.changes.observe { [weak self] in self?.refresh() },
            Self.observe(NSWindow.willBeginSheetNotification) { [weak self] parent in
                guard let self, let parent else { return }
                sheets.append(parent.windowNumber)
                refresh()
                for pin in pins where pin.panel.isVisible { pin.panel.show() }
            },
            Self.observe(NSWindow.didEndSheetNotification) { [weak self] parent in
                guard let self, let parent else { return }
                sheets.removeAll { $0 == parent.windowNumber }
                refresh()
            },
        ].compactMap(\.self)
    }
    private static func observe(_ name: Notification.Name, _ body: @escaping @MainActor @Sendable (NSWindow?) -> Void) -> Subscription {
        // 凭据只在主线程取用一次，用来撤销。
        nonisolated(unsafe) let token = NotificationCenter.default.addObserver(forName: name, object: nil, queue: nil) { note in
            let window = note.object as? NSWindow
            MainActor.assumeIsolated { body(window) }
        }
        return Subscription { NotificationCenter.default.removeObserver(token) }
    }

    // MARK: 菜单

    private func menu(for pin: Pin) -> [NSMenuItem] {
        // 菜单挂在窗口上，菜单项若反过来强持有贴图，关掉后窗口和图像都放不掉。
        func act(_ body: @escaping (PinComponent, Pin) -> Void) -> () -> Void { { [weak self, weak pin] in if let self, let pin { body(self, pin) } } }
        func zoom(by factor: CGFloat) -> () -> Void { act { $1.panel.setZoom($1.panel.zoom * factor) } }
        let kind = pin.content.kind, alpha = Int((pin.panel.alphaValue * 100).rounded())
        var items = [NSMenuItem.sectionHeader(title: pin.title)]
        if let clipboard {
            items.append(PinMenuItem("复制", symbol: "doc.on.doc", key: "c", run: act { me, pin in
                me.run(pin, done: "已复制") { content, _ async throws(ActionError) in try await clipboard.write(content) }
            }))
        }
        if files != nil {
            items.append(PinMenuItem(kind == .image ? "保存…" : "存为图片…", symbol: "square.and.arrow.down", key: "s", isEnabled: savers == 0, run: act { me, pin in
                me.run(pin, done: "已保存", isAsking: true) { content, chosen async throws(ActionError) in try await me.save(pin, content, onChosen: chosen) }
            }))
        }
        if let handoff {
            items += handoff.actions(at: .pinMenu, for: kind, target: nil).map { action in
                PinMenuItem(action.title, symbol: action.symbol, run: act { me, pin in
                    me.run(pin) { content, _ async throws(ActionError) in
                        try await handoff.perform(action.id, at: .pinMenu, input: content, version: nil, target: nil).release()
                    }
                })
            }
        }
        let equals = PinMenuItem("放大", key: "=", run: zoom(by: 1.25))   // 不按 ⇧ 也能放大
        equals.isHidden = true; equals.allowsKeyEquivalentWhenHidden = true
        let opacity = NSMenuItem(title: "不透明度", action: nil, keyEquivalent: ""), choices = NSMenu()
        choices.autoenablesItems = false
        choices.items = [100, 80, 60, 40, 20].map { percent in
            PinMenuItem("\(percent)%", isOn: alpha == percent, run: act { $1.panel.alphaValue = CGFloat(percent) / 100 })
        }
        opacity.image = NSImage(systemSymbolName: "circle.lefthalf.filled", accessibilityDescription: nil)
        opacity.submenu = choices
        items += [
            .separator(),
            PinMenuItem("放大", symbol: "plus.magnifyingglass", key: "+", run: zoom(by: 1.25)), equals,
            PinMenuItem("缩小", symbol: "minus.magnifyingglass", key: "-", run: zoom(by: 1 / 1.25)),
            PinMenuItem("原尺寸", symbol: "1.magnifyingglass", key: "0", isEnabled: !pin.panel.isOriginal, run: act { $1.panel.restoreSize() }),
            opacity,
            .separator(),
            PinMenuItem("隐藏全部贴图", symbol: "eye.slash", run: act { me, _ in me.hideAll() }),
            PinMenuItem("关闭", symbol: "xmark", key: "w", run: act { me, pin in me.close(pin) }),
        ]
        return items
    }

    private typealias Work = @MainActor (_ content: Content, _ onChosen: @escaping @MainActor () -> Void) async throws(ActionError) -> Void
    /// 菜单里的操作由贴图自己跑，失败也由它自己说明。停用时取消并等它们都结束。
    /// 开始时就另记一份引用：复制完顺手关掉贴图是常见动作，已经开始的要做完（见 `close`）。
    private func run(_ pin: Pin, done: String? = nil, isAsking: Bool = false, _ work: @escaping Work) {
        let id = UUID(), content: Content
        do { content = try pin.content.transferred(to: owner) } catch { return report(error, of: pin) }
        jobs[id] = Job(pin: pin, task: Task { [weak self] in
            do throws(ActionError) {
                try await work(content) { self?.jobs[id]?.isAsking = false }
                if let done { pin.panel.notify(done) }
            } catch { self?.report(error, of: pin) }
            content.release()
            self?.jobs[id] = nil
        }, isAsking: isAsking)
    }
    private func report(_ error: ActionError, of pin: Pin) {
        guard error != .cancelled, owner.isActive, curtain?.isDrawn != true else { return }   // 正在截屏时不能多出一扇窗
        let text = Self.text(for: error), place = pin.panel.frame, areas = environment.screens().map(\.visible)
        if pin.panel.isVisible { return pin.panel.notify(text, isError: true) }
        notice.show(text, over: place, in: areas.first { $0.intersects(place) } ?? areas.first ?? place, isError: true)
    }
    private static func text(for error: ActionError) -> String {
        switch error {
        case .failed(_, let text), .needsSetup(let text): text
        case .disabled, .missing, .notAccepted: "这个功能现在不可用"
        case .busy: "正在忙，请稍后再试"
        case .needsPermission: "还没有得到系统授权"
        case .cancelled, .stale: "没有完成，请重试"
        }
    }

    // MARK: 保存与关闭

    /// 只标记，不关窗：同批后一张保存失败时，这一张也要留着（PLG-06）。
    private func save(_ pin: Pin, _ content: Content, onChosen: @escaping @MainActor () -> Void = {}) async throws(ActionError) {
        guard let files else { throw .missing(Capability.imageFiles.id) }
        let image: ImageRef, isRendered: Bool
        switch content {
        case .image(let ref): image = ref; isRendered = false
        default: image = try pin.panel.page!.image(owner: owner); isRendered = true
        }
        savers += 1; refresh()
        defer { savers -= 1; refresh(); if isRendered { image.release() } }
        _ = try await files.save(image, suggestedName: pin.fileName, onChosen: onChosen)
        pin.isSaved = true
    }
    public var unsaved: [UnsavedItem] {
        pins.filter { !$0.isSaved }.sorted { $0.number < $1.number }.map { pin in
            UnsavedItem(id: pin.source.current, title: pin.title) { [self] () async throws(ActionError) in
                let content = try pin.content.transferred(to: owner)
                defer { content.release() }
                try await save(pin, content)
            }
        }
    }

    /// 只释放这一扇自己的引用（PIN-04）。保存面板还开着就一起收起；已经开始的复制与写文件让它做完，否则内容会不声不响地丢掉。
    package func close(_ pin: Pin) {
        guard let index = pins.firstIndex(where: { $0 === pin }) else { return }
        pins.remove(at: index)
        for job in jobs.values where job.pin === pin && job.isAsking { job.task.cancel() }
        pin.panel.dismiss()
        pin.content.release()
        if pins.isEmpty { watches.forEach { $0.cancel() }; watches = []; sheets = [] }
    }
    public func shutdown() async throws(ActionError) {
        while let pin = pins.last { close(pin) }
        jobs.values.forEach { $0.task.cancel() }
        while let job = jobs.first { await job.value.task.value; jobs[job.key] = nil }
        notice.dismiss()
    }
}
