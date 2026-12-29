import AppKit
import Contracts
import Look
import Words

/// 贴图：每张一扇浮窗，各自持有自己的内容，来源关掉或停用都不受影响（PIN-01）。
public final class PinComponent: Component {
    public nonisolated static let manifest = ComponentManifest(
        id: "capture.pin", title: name("贴图"), summary: tr("把图片或文字钉在最前"), enabledByDefault: true,
        actions: [
            ActionDescriptor(id: "capture.pin.pin", title: name("钉住"), aliases: synonyms("贴图、图钉、钉图、置顶"), symbol: "pin",
                             accepts: [.image, .text, .lines],
                             entries: [.selectionToolbar, .editorToolbar, .resultPanel, .intake, .service], placement: .init(.primary, 70), replacesSource: true),
            ActionDescriptor(id: "capture.pin.fromClipboard", title: name("从剪贴板钉住"), aliases: synonyms("贴图、图钉、钉图、置顶、钉住剪贴板"), symbol: "pin",
                             requires: [Capability.clipboard.id], effects: [.readsClipboard], placement: .init(.more, 70)),
            ActionDescriptor(id: "capture.pin.hideAll", title: name("隐藏全部贴图"), aliases: synonyms("隐藏图钉"), symbol: "eye.slash", role: .whileLive, placement: .init(.more, 71)),
            ActionDescriptor(id: "capture.pin.restoreAll", title: name("显示隐藏的贴图"), aliases: synonyms("恢复全部贴图、显示贴图、显示图钉"), symbol: "eye", role: .whileLive, placement: .init(.more, 72), entryTitles: [.settings: tr("显示")]),
            // 贴图从不主动拿键盘，没有它，只用键盘或旁白的人够不到贴图（HST-07）。
            ActionDescriptor(id: "capture.pin.focus", title: name("用键盘操作贴图"), aliases: synonyms("选中贴图、切换贴图"), symbol: "keyboard", role: .whileLive, placement: .init(.more, 73)),
            // 穿透的贴图鼠标点不到，角上的按钮也可能被挡住，所以要有一条不靠鼠标的路（PIN-05）。
            ActionDescriptor(id: "capture.pin.cancelThrough", title: name("取消鼠标穿透"), aliases: synonyms("取消穿透、鼠标穿透、贴图点不到"), symbol: "cursorarrow.and.square.on.square.dashed", role: .whileLive, placement: .init(.more, 74)),
            // 还在问的时候再按不另开一扇窗，把开着的那扇带回来。
            ActionDescriptor(id: "capture.pin.closeAll", title: name("关闭全部贴图…"), aliases: synonyms("全部关闭、关闭贴图、关闭图钉"), symbol: "xmark", role: .whileLive, onRepeat: .reveal,
                             placement: .init(.more, 75), entryTitles: [.settings: tr("全部关闭…")]),
            .fixedKey("capture.pin.key.close", tr("关闭"), in: .pin, KeyCombo(13, .command)),
            .fixedKey("capture.pin.key.copy", tr("复制"), in: .pin, KeyCombo(8, .command)),
        ],
        optional: [Capability.curtain.id, Capability.clipboard.id, Capability.imageFiles.id,
                   Capability.handoff.id, Capability.systemEvents.id, Capability.unsaved.id],
        background: tr("有贴图时留意锁屏和显示器变化，关掉最后一张即停止"), symbol: "pin")

    @MainActor package final class Pin {
        /// 直接编辑完会换成新图。
        package fileprivate(set) var content: Content
        package let panel: PinPanel
        /// 换贴图的顺序，不随前后叠放变化。
        let number: Int
        /// 停用前的询问、旁白与菜单都靠它分清是哪一张，所以带编号。
        let title: String, fileName: String
        let source = ContentSource()
        /// 用户隐藏与锁屏隐藏分开记，都只由用户清除：「显示隐藏的贴图」，或指名打开这一张（PIN-04）。
        package fileprivate(set) var hidden = false, hiddenByLock = false
        /// 最近一次存到了哪里。
        package fileprivate(set) var savedURL: URL?
        package var isSaved: Bool { savedURL != nil }
        /// 画布盖着，用户可能已经画了东西。画布还没出来时不算。
        var isCovered: Bool { panel.isEditing && panel.cover != nil }
        /// 换上编辑好的图，旧图的引用当场放掉。窗口、编号、位置与倍数都不动。
        fileprivate func replace(with image: ImageRef) {
            panel.show(image)
            content.release(); content = .image(image)
            small = nil; savedURL = nil
            source.advance()
        }
        /// 逐项处理窗里的小图，用到时才画。另存一份小的，不占着原图。
        fileprivate var thumbnail: CGImage? {
            if small == nil { small = makeThumbnail() }
            return small
        }
        private var small: CGImage?
        private func makeThumbnail() -> CGImage? {
            let limit = CGSize(width: 224, height: 144)
            guard case .image(let image) = content else { return panel.page?.thumbnail(within: limit) }
            let pixels = CGSize(width: image.width, height: image.height)
            guard let context = CGContext.thumbnail(pixels.scaled(PinLayout.fit(pixels, within: limit))), let picture = try? image.cgImage() else { return nil }
            context.interpolationQuality = .high
            context.draw(picture, in: CGRect(x: 0, y: 0, width: context.width, height: context.height))
            return context.makeImage()
        }
        init(_ content: Content, panel: PinPanel, number: Int, title: String, fileName: String) {
            self.content = content; self.panel = panel; self.number = number; self.title = title; self.fileName = fileName
        }
    }
    /// 由后到前，与屏幕上的叠放一致。
    package private(set) var pins: [Pin] = []
    package var environment = PinEnvironment.system

    private let owner: Owner
    private let clipboard: (any Clipboard)?, files: (any ImageFiles)?, handoff: (any ActionHandoff)?, gate: UnsavedGate?
    private let curtain: Curtain?, events: (any SystemEvents)?
    private var watches: [Subscription] = []
    /// isAsking：还在等用户，如停在保存面板上没有选定位置，或正在贴图上编辑。关掉这张贴图就不用再等。
    private struct Job { let pin: Pin, task: Task<Void, Never>; var isAsking: Bool }
    private var jobs: [UUID: Job] = [:]
    /// 正挂着提示窗的窗口编号，以及正在进行的保存。它们在普通层级，这时贴图要让到同一层、排在后面，否则会盖住询问（PLG-03）。
    private var sheets: [Int] = [], savers = 0
    private var count = 0
    private var stamp = (text: "", uses: 0)
    /// 贴图已不在屏幕上时，它的操作失败由这里说明。
    let notice = PinToast()
    let bar = PinBar()
    /// 指针指着的、菜单开着的。
    private weak var hovered: Pin?, menuPin: Pin?
    /// 离开后等一会儿再收起；拖动或缩放时等它停下。
    private var leaving: Task<Void, Never>?, settling: Task<Void, Never>?
    /// 可交接的动作变了，按钮要重排。菜单开着时先记下，收起后再补。
    private var isBarStale = false
    /// 工具条上摆着的那个交接动作。
    private var shownOffer: ActionID?

    public init(context: ComponentContext) throws(ActionError) {
        owner = context.owner
        clipboard = try? context.service(.clipboard); files = try? context.service(.imageFiles)
        handoff = try? context.service(.handoff); gate = try? context.service(.unsaved)
        curtain = try? context.service(.curtain); events = try? context.service(.systemEvents)
        bar.onHover = { [weak self] in $0 ? self?.updateBar() : self?.leaveBar() }
        bar.onEnd = { [weak self] in self?.endTuning(isDone: $0) }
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
        case "capture.pin.cancelThrough": for pin in pins where pin.panel.isThrough { setThrough(false, pin) }
        case "capture.pin.closeAll":
            for pin in pins {
                guard await settleEdit(of: pin) else { throw Self.unfinished }
            }
            if pins.contains(where: { !$0.isSaved }) {
                guard let gate else { throw .missing(Capability.unsaved.id) }
                try await gate.settle()
            }
            pins.forEach(close)
        default: throw .notAccepted
        }
        return .empty
    }
    /// 只有「关闭全部贴图…」会停在询问上；那扇窗在普通层级，切去别的应用就被盖住了。
    public func control(_ control: SessionControl, session: InvocationID) { if control == .reveal { environment.toFront() } }
    public func availability(of action: ActionID) -> ActionError? {
        switch action {
        case "capture.pin.hideAll": pins.contains { !$0.hidden && !$0.hiddenByLock } ? nil : .stale
        case "capture.pin.restoreAll": pins.contains { $0.hidden || $0.hiddenByLock } ? nil : .stale
        case "capture.pin.focus": pins.contains(where: isVisible) ? nil : .stale
        case "capture.pin.cancelThrough": pins.contains { $0.panel.isThrough } ? nil : .stale
        case "capture.pin.closeAll": pins.isEmpty ? .stale : nil
        default: nil
        }
    }

    public var holdings: [Holding] {
        guard !pins.isEmpty else { return [] }
        let hidden = pins.count { $0.hidden || $0.hiddenByLock }, show: ActionID = "capture.pin.restoreAll", close: ActionID = "capture.pin.closeAll"
        // 界面规格第 5 节：菜单只列藏着的和穿透的，各带张数，点那一行就执行。
        let menu = [Holding(title: tr("显示隐藏的贴图"), symbol: "eye.slash", count: hidden, action: show),
                    Holding(title: tr("取消穿透"), symbol: PinMarks.throughSymbol, count: pins.count { $0.panel.isThrough }, action: "capture.pin.cancelThrough")].filter { $0.count > 0 }
        return [Holding(title: tr("\(pins.count) 张贴图"), symbol: "pin", count: 0, action: hidden > 0 ? show : close,
                        detail: hidden > 0 ? tr("\(hidden) 张隐藏") : nil, more: hidden > 0 ? [close] : [], menu: menu)]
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
            panel.onClose = { [weak self, weak pin] in if let self, let pin { leave(pin) } }
            panel.onOpen = { [weak self, weak pin] in
                guard let self, let pin, let offer = offer(for: pin), offer.entry == .pinInline else { return false }
                edit(pin, with: offer.action.id)
                return true
            }
            panel.onFocus = { [weak self, weak pin] in if let self, let pin { bringForward(pin); updateBar() } }
            panel.onBlur = { [weak self] in self?.leaveBar() }
            panel.onCycle = { [weak self, weak pin] in if let self, let pin { cycle(from: pin, forward: $0) } }
            panel.onHover = { [weak self, weak pin] in if let self, let pin { hover(pin, isInside: $0) } }
            panel.onMove = { [weak self, weak pin] in if let self, let pin { moved(pin) } }
            panel.onResize = { [weak self, weak pin] in if let self, let pin { settle(pin) } }
            panel.onMenu = { [weak self, weak pin] in if let self { menuPin = $0 ? pin : nil; if !$0 { leaveBar() } } }
            panel.onExitThrough = { [weak self, weak pin] in if let self, let pin { setThrough(false, pin) } }
            panel.place(spot(for: panel.natural, isImage: content.kind == .image, at: target))
            pins.append(pin)
            watch()
            refresh()
        } catch { content.release(); throw error }
    }
    /// 同一秒钉的几张加序号：全部保存到同一个文件夹时，后一张的默认名不能与前一张相同。
    func nextFileName() -> String {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX"); format.dateFormat = "yyyy-MM-dd HH.mm.ss"
        let now = format.string(from: .now)
        stamp = (now, now == stamp.text ? stamp.uses + 1 : 1)
        return tr("贴图 \(now)") + (stamp.uses > 1 ? " \(stamp.uses)" : "")
    }
    private static func face(of content: Content, number: Int) throws(ActionError) -> (PinBoard.Body, String) {
        let rows: [TextPage.Row]
        switch content {
        case .image(let image): return (.image(PinImageView(image)), tr("贴图 \(String(number))（\(String(image.width)) × \(String(image.height))）"))
        case .text(let text):
            rows = text.trimmingCharacters(in: .newlines).split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).map { .init(text: String($0)) }
        case .lines(let lines): rows = lines.map { .init(text: $0.text, translation: $0.translation) }
        default: throw .notAccepted
        }
        guard let first = rows.lazy.map({ $0.text.trimmingCharacters(in: .whitespaces) }).first(where: { !$0.isEmpty })
        else { throw .failed(.internalError, tr("没有可以钉住的文字")) }
        let excerpt = "\(first.prefix(12))\(first.count > 12 ? "…" : "")"
        return (.text(PinTextView(rows)), tr("贴图 \(String(number))（\(excerpt)）"))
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
        if let pin = bar.pin, !pin.isVisible { bar.hide() }
    }
    /// 贴图要排在它后面：挂着提示窗的窗口，或正开着的保存面板；有几扇时取最靠后的。
    private var ceiling: Int? {
        let panels = savers == 0 ? [] : NSApp.windows.filter { $0 is NSSavePanel && $0.isVisible }.map(\.windowNumber), all = sheets + panels
        if all.isEmpty { return nil }
        return NSWindow.windowNumbers(options: [])?.lazy.map(\.intValue).last(where: all.contains) ?? all.last
    }
    private func hideAll() { pins.forEach { $0.hidden = true }; refresh(); announce() }
    /// 不经过动作的变化（右键菜单、关闭按钮、锁屏），「正在运行」页要靠它知道张数变了。
    private func announce() { handoff?.changes.send() }
    private func bringForward(_ pin: Pin) {
        guard let index = pins.firstIndex(where: { $0 === pin }) else { return }
        pins.append(pins.remove(at: index))
    }
    /// 指名打开这一张（`UnsavedItem.reveal`）：藏着的也要露出来，否则点了没反应。别的贴图不动。
    private func reveal(_ pin: Pin) {
        guard pins.contains(where: { $0 === pin }) else { return }
        pin.hidden = false; pin.hiddenByLock = false
        pin.panel.rescue()
        bringForward(pin)
        refresh(); announce()
        if isVisible(pin) { pin.panel.focus() }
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
                case .locked: pins.forEach { $0.hiddenByLock = true }; refresh(); announce()
                case .displaysChanged: pins.forEach(rescue)
                case .unlocked, .willSleep, .didWake: break
                }
            },
            curtain?.changes.observe { [weak self] in self?.refresh() },
            handoff?.changes.observe { [weak self] in self?.refreshOffer() },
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

    // MARK: 工具条

    /// 此刻工具条该在哪张旁边。指针停在工具条上时不换；指着的排在键盘选中的前面。
    private var barTarget: Pin? {
        let pointed = bar.isVisible && bar.frame.contains(environment.pointer()) ? pins.first { $0.panel === bar.pin } : nil
        return [pointed, hovered, pins.last { $0.panel.isKeyWindow }].lazy.compactMap(\.self).first { isVisible($0) && !$0.panel.isEditing }
    }
    private func updateBar() {
        leaving?.cancel()
        guard settling == nil, menuPin == nil, !bar.isTuning else { return }
        defer { isBarStale = false }
        guard let pin = barTarget else { return bar.hide() }
        if isBarStale || bar.pin !== pin.panel { bar.show(tools(for: pin), on: pin.panel) }
    }
    /// 能在贴图上直接编辑就用它，否则取菜单里排最前的。
    private func offer(for pin: Pin) -> (action: ActionDescriptor, entry: EntryID)? {
        for entry in [EntryID.pinInline, .pinMenu] {
            if let action = handoff?.actions(at: entry, for: pin.content.kind, target: nil).first { return (action, entry) }
        }
        return nil
    }
    /// 任何会话的开始、结束与每次进度都会通知到这里，按钮没变就不碰工具条：重排会丢掉悬停、提示、旁白的位置和正按着的那一下。
    private func refreshOffer() {
        guard let pin = pins.first(where: { $0.panel === bar.pin }) else { return }   // 没露面，出来时本来就会重排
        isBarStale = offer(for: pin)?.action.id != shownOffer
        if isBarStale { updateBar() }
    }
    /// 从贴图到工具条要跨过一道空隙，所以不立即收起。
    private func leaveBar() {
        leaving?.cancel()
        leaving = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            if !Task.isCancelled { self?.updateBar() }
        }
    }
    private func hover(_ pin: Pin, isInside: Bool) {
        if isInside { hovered = pin; updateBar() } else if hovered === pin { hovered = nil; leaveBar() }
    }
    private func moved(_ pin: Pin) {
        if environment.isPressed() { return settle(pin) }   // 正在拖，子窗口由系统带着走
        pin.panel.updateMarks()
        if bar.pin === pin.panel { bar.place(in: pin.panel.area) }
    }
    /// 拖动和缩放时收起，停下后再出现。系统接管的拖动没有结束通知，所以隔一会儿看一次鼠标键。
    private func settle(_ pin: Pin) {
        guard settling != nil || bar.pin === pin.panel else { return }
        bar.hide()
        settling?.cancel()
        settling = Task { [weak self] in
            repeat { try? await Task.sleep(for: .milliseconds(300)) } while !Task.isCancelled && self?.environment.isPressed() == true
            guard !Task.isCancelled, let self else { return }
            settling = nil
            updateBar()
        }
    }
    func tools(for pin: Pin) -> [[NSView]] {
        func button(_ name: String, _ symbol: String, _ key: String? = nil, _ body: @escaping (PinComponent, Pin) -> Void) -> NSView {
            FloatingBarButton(name, symbol: symbol, key: key) { [weak self, weak pin] in if let self, let pin { body(self, pin) } }
        }
        let first = offer(for: pin)
        shownOffer = first?.action.id
        let more = FloatingBarButton(tr("更多"), symbol: "ellipsis", key: "⌘K") { [weak self, weak pin] in
            if let bar = self?.bar.contentView { pin?.panel.openMenu(at: CGPoint(x: 0, y: -4), in: bar) }
        }
        more.cell?.setAccessibilityRole(.menuButton)
        return [
            [button(tr("不透明度"), PinBar.opacitySymbol) { $0.tune($1) }],
            [first.map { action, entry in
                button(action.entryTitles[entry] ?? action.title, action.symbol) {
                    if $0.bar.isRepeatedClick { return }
                    entry == .pinInline ? $0.edit($1, with: action.id) : $0.hand($1, to: action.id)
                }
             },
             clipboard == nil ? nil : button(tr("复制"), "square.on.square", "⌘C") { $0.copy($1) }, more].compactMap(\.self),
            [button(tr("关闭"), "xmark", "⌘W") { $0.leave($1) }],
        ]
    }
    private func tune(_ pin: Pin) {
        guard isVisible(pin) else { return }
        settling?.cancel(); settling = nil
        bar.tune(pin.panel) { [weak panel = pin.panel] in panel?.alphaValue = $0 }
    }
    private func endTuning(isDone: Bool) {
        let pin = bar.pin, goesBack = isDone && bar.cameFromPin
        bar.hide()
        if goesBack { pin?.takeKey() }
        updateBar()
    }
    private func setThrough(_ isOn: Bool, _ pin: Pin) {
        if bar.pin === pin.panel { bar.hide() }
        pin.panel.setThrough(isOn)
        updateBar()
    }

    // MARK: 菜单

    private func menu(for pin: Pin) -> [NSMenuItem] {
        // 菜单挂在窗口上，菜单项若反过来强持有贴图，关掉后窗口和图像都放不掉。
        func act(_ body: @escaping (PinComponent, Pin) -> Void) -> () -> Void { { [weak self, weak pin] in if let self, let pin { body(self, pin) } } }
        // 缩放平时用滚轮和捏合，菜单里不列，按键照常有效。
        func zoom(_ title: String, _ key: String, by factor: CGFloat) -> NSMenuItem {
            let item = PinMenuItem(title, key: key, run: act { $1.panel.setZoom($1.panel.zoom * factor) })
            item.isHidden = true; item.allowsKeyEquivalentWhenHidden = true
            return item
        }
        let kind = pin.content.kind, zoomIn = tr(key: .init("view.zoomIn", defaultValue: "放大", comment: "看图时放大"))
        var items: [NSMenuItem] = []
        if clipboard != nil { items.append(PinMenuItem(tr("复制"), symbol: "square.on.square", key: "c", run: act { $0.copy($1) })) }
        if files != nil {
            items.append(PinMenuItem(kind == .image ? tr("保存…") : tr("存为图片…"), symbol: "square.and.arrow.down", key: "s", isEnabled: savers == 0, run: act { me, pin in
                me.run(pin, done: tr("已保存"), isAsking: true) { content, chosen async throws(ActionError) in try await me.save(pin, content, onChosen: chosen) }
            }))
        }
        if let handoff {
            items += handoff.actions(at: .pinMenu, for: kind, target: nil).map { action in
                PinMenuItem(action.entryTitles[.pinMenu] ?? action.title, symbol: action.symbol, run: act { $0.hand($1, to: action.id) })
            }
        }
        let opacity = PinMenuItem(tr("不透明度"), symbol: PinBar.opacitySymbol, run: act { $0.tune($1) })
        opacity.badge = NSMenuItemBadge(string: PinBar.percent(pin.panel.alphaValue))
        items += [
            .separator(),
            zoom(zoomIn, "+", by: 1.25), zoom(zoomIn, "=", by: 1.25), zoom(tr(key: .init("view.zoomOut", defaultValue: "缩小", comment: "看图时缩小")), "-", by: 1 / 1.25),   // 不按 ⇧ 也能放大
            PinMenuItem(tr("原尺寸"), symbol: "1.square", key: "0", isEnabled: !pin.panel.isOriginal, run: act { $1.panel.restoreSize() }),
            opacity,
            PinMenuItem(tr("鼠标穿透"), symbol: PinMarks.throughSymbol, isOn: pin.panel.isThrough, run: act { $0.setThrough(!$1.panel.isThrough, $1) }),
            .separator(),
            PinMenuItem(tr("隐藏全部贴图"), symbol: "eye.slash", run: act { me, _ in me.hideAll() }),
            PinMenuItem(tr("关闭"), symbol: "xmark", key: "w", run: act { me, pin in me.leave(pin) }),
        ]
        return items
    }

    private func copy(_ pin: Pin) {
        guard let clipboard else { return }
        run(pin, done: tr("已复制")) { content, _ async throws(ActionError) in try await clipboard.write(content) }
    }
    private func hand(_ pin: Pin, to action: ActionID) {
        guard let handoff else { return }
        run(pin) { content, _ async throws(ActionError) in
            try await handoff.perform(action, at: .pinMenu, input: content, version: nil, target: nil).release()
        }
    }

    private typealias Work = @MainActor (_ content: Content, _ onChosen: @escaping @MainActor () -> Void) async throws(ActionError) -> Void
    /// 菜单里的操作由贴图自己跑，失败也由它自己说明。停用时取消并等它们都结束。
    /// 开始时就另记一份引用：复制完顺手关掉贴图是常见动作，已经开始的要做完（见 `close`）。
    /// 返回是否已经开始。
    @discardableResult private func run(_ pin: Pin, done: String? = nil, isAsking: Bool = false, _ work: @escaping Work) -> Bool {
        let id = UUID(), content: Content
        do { content = try pin.content.transferred(to: owner) } catch { report(error, of: pin); return false }
        jobs[id] = Job(pin: pin, task: Task { [weak self] in
            do throws(ActionError) {
                try await work(content) { self?.jobs[id]?.isAsking = false }
                if let done { pin.panel.notify(done) }
            } catch { self?.report(error, of: pin) }
            content.release()
            self?.jobs[id] = nil
        }, isAsking: isAsking)
        return true
    }
    private func report(_ error: ActionError, of pin: Pin) {
        guard error != .cancelled, owner.isActive, curtain?.isDrawn != true else { return }   // 正在截屏时不能多出一扇窗
        let text = Self.text(for: error), place = pin.panel.frame, areas = environment.screens().map(\.visible)
        if pin.panel.isVisible { return pin.panel.notify(text, isError: true) }
        notice.show(text, over: place, in: areas.first { $0.intersects(place) } ?? areas.first ?? place, isError: true)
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

    // MARK: 直接编辑

    /// 编辑那边在贴图正上方盖一层画布，用户完成后交回合成图，原地换上。没有标注就是取消，贴图不变。
    private func edit(_ pin: Pin, with action: ActionID) {
        guard let handoff, !pin.panel.isEditing else { return }
        let target = ScreenTarget.window(.init(number: CGWindowID(clamping: pin.panel.windowNumber), processID: ProcessInfo.processInfo.processIdentifier))
        guard run(pin, isAsking: true, { [weak self, weak pin] content, _ async throws(ActionError) in
            defer { if let pin { self?.endEditing(pin) } }
            let made = try await handoff.perform(action, at: .pinInline, input: content, version: nil, target: target)
            guard let self, let pin, pins.contains(where: { $0 === pin }) else { made.release(); throw .cancelled }
            // 两边大小相同是说好的；不同就会拉伸变形，宁可不换。
            guard case .image(let image) = made, image.pointSize == pin.panel.natural else { made.release(); throw .notAccepted }
            pin.replace(with: image)
            announce()
        }) else { return }
        if bar.pin === pin.panel { bar.hide() }
        pin.panel.beginEditing()
        // 画布只排在自己这张上面，先提到别的贴图前面。
        bringForward(pin)
        if isVisible(pin) { pin.panel.show() }
    }
    private func endEditing(_ pin: Pin) {
        guard pins.contains(where: { $0 === pin }) else { return }
        pin.panel.endEditing(isPointed: isVisible(pin) && !pin.panel.isThrough && pin.panel.frame.contains(environment.pointer()))
        updateBar()
    }
    /// 等画布完成的上限，测试会改短。合成要不了这么久；没合成出来时画布留着、说明原因，这边收不到通知，只能等到时限。
    var patience = Duration.seconds(5)
    /// 正在编辑就先当作完成，等换好图。返回假：画布还在，后面的事不要做，标注才不会丢。
    private func settleEdit(of pin: Pin) async -> Bool {
        guard pin.isCovered else { return true }
        pin.panel.cover?.performClose(nil)
        let deadline = ContinuousClock.now + patience
        while pin.panel.isEditing, .now < deadline, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(10)) }
        return !pin.panel.isEditing
    }
    private static var unfinished: ActionError { .failed(.image, text(for: .stale)) }
    /// 用户要关这一张。
    private func leave(_ pin: Pin) {
        guard pin.isCovered else { return close(pin) }
        Task { if await settleEdit(of: pin) { close(pin) } }
    }
    /// 屏幕变了，够不着的收回来。画布要盖准贴图，所以先完成再挪。
    private func rescue(_ pin: Pin) {
        guard pin.isCovered, !pin.panel.isReachable(share: 0.5) else { return pin.panel.rescue(share: 0.5) }
        Task {
            _ = await settleEdit(of: pin)
            pin.panel.rescue(share: 0.5)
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
        let version = pin.source.current
        savers += 1; refresh()
        defer { savers -= 1; refresh(); if isRendered { image.release() } }
        let url = try await files.save(image, suggestedName: pin.fileName, onChosen: onChosen).url
        if pin.source.current == version { pin.savedURL = url }   // 存的时候换过图，存下的就是旧的
    }
    public var unsaved: [UnsavedItem] {
        // 正在编辑的存过也列：画布里可能有标注，只关贴图时没有别人替它说。
        pins.filter { !$0.isSaved || $0.isCovered }.sorted { $0.number < $1.number }.map { pin in
            UnsavedItem(id: pin.source.current, title: pin.title, save: { [self] () async throws(ActionError) in
                let wasEditing = pin.isCovered
                guard await settleEdit(of: pin) else { throw Self.unfinished }
                if wasEditing, pin.isSaved { return }   // 什么也没画
                let content = try pin.content.transferred(to: owner)
                defer { content.release() }
                try await save(pin, content)
            }, detail: pin.isCovered ? tr("编辑中") : pin.hidden || pin.hiddenByLock ? tr("隐藏中") : tr("钉在最前"), thumbnail: pin.thumbnail, savedLocation: { pin.savedURL }, reveal: { [weak self, weak pin] in if let self, let pin { reveal(pin) } })
        }
    }

    /// 只释放这一扇自己的引用（PIN-04）。保存面板还开着就一起收起；已经开始的复制与写文件让它做完，否则内容会不声不响地丢掉。
    package func close(_ pin: Pin) {
        guard let index = pins.firstIndex(where: { $0 === pin }) else { return }
        pins.remove(at: index)
        for job in jobs.values where job.pin === pin && job.isAsking { job.task.cancel() }
        if bar.pin === pin.panel { bar.hide() }
        if menuPin === pin { menuPin = nil }
        pin.panel.dismiss()
        pin.content.release()
        if pins.isEmpty {
            watches.forEach { $0.cancel() }; watches = []; sheets = []
            leaving?.cancel(); settling?.cancel(); settling = nil
            bar.close()
        }
        announce()
    }
    public func shutdown() async throws(ActionError) {
        while let pin = pins.last { close(pin) }
        jobs.values.forEach { $0.task.cancel() }
        while let job = jobs.first { await job.value.task.value; jobs[job.key] = nil }
        notice.dismiss()
    }
}
