import AppKit
import Contracts
import Selection
import TranslateCommon
import Words

/// 文字翻译与截图翻译。前者每份内容一扇窗，窗口就绪即返回；后者的译文留在选区里。翻译由各引擎组件做，OCR 由 OCR 组件做，这里一个都不认识。
public final class TranslatePanelComponent: Component {
    public nonisolated static let manifest = ComponentManifest(
        id: "translate.panel", title: name("翻译"), enabledByDefault: true,
        actions: [
            // `effects` 为空是有意的，系统选词、拖入这两个外部入口因此才进得来：从那里来的只开窗，外接的要等用户在窗里点「发送…」或改过字才发。
            // 会借剪贴板、发 ⌘C 的取词只在空手从快捷键、菜单来时做，外部入口必须带着内容来，走不到那一步。
            ActionDescriptor(id: "translate.text", title: name("文字翻译"), aliases: synonyms("翻译、翻译所选文字、作为原文翻译"), symbol: "translate",
                             accepts: [.empty, .text, .lines], followsSource: true, entries: [.menu, .search, .hotkey, .service, .intake, .resultPanel],
                             requires: [.translateEngine], failureTitle: tr("没有翻译"),
                             entryTitles: [.intake: tr("作为原文翻译"), .service: tr("翻译所选文字")]),
            ActionDescriptor(id: "translate.shot", title: name("截图翻译"), aliases: synonyms("框选翻译"), symbol: "translate",
                             requires: [Capability.selection.id, Capability.handoff.id, TranslatePanelComponent.reader, .translateEngine], permissions: [.screenCapture], onRepeat: .reveal,
                             effects: [.capturesScreen], placement: .init(.more, 110), failureTitle: tr("没有翻译")),
            ActionDescriptor(id: "translate.image", title: name("翻译"), symbol: "translate", accepts: [.image], followsSource: true, entries: [.selectionToolbar],
                             requires: [Capability.handoff.id, Capability.selectionAccessory.id, TranslatePanelComponent.reader, .translateEngine], placement: .init(.primary, 60),
                             failureTitle: tr("没有翻译"), staysInSelection: true),
            .fixedKey("translate.key.run", tr("翻译"), in: .translatePanel, KeyCombo(36, .command)),
        ],
        optional: [Capability.handoff.id, Capability.clipboard.id, Capability.preferences.id, Capability.translationDirectory.id, Capability.routePreference.id, Capability.reveal.id,
                   Capability.selectedText.id, Capability.permissions.id],
        permissions: [.screenCapture: tr("截图翻译时才读取屏幕"), .accessibility: tr("按快捷键翻译时读取选中的文字")], symbol: "translate", isShared: true, optionalPermissions: [.accessibility])
    /// OCR 组件开着才有的记号。
    private nonisolated static let reader: CapabilityID = "ocr.text"

    private struct Panel { let model: PanelModel, surface: any PanelSurface }
    /// 测试换掉其中的停顿。
    var tools: PanelModel.Tools
    private let preferences: (any Preferences)?
    /// 最近用过的在最后。
    private var panels: [Panel] = []
    private let selection: (any SelectionService)?, accessories: (any SelectionAccessories)?
    private let selectedText: (any SelectedTextSource)?, permissions: (any PermissionGate)?
    private var watch: Subscription?
    /// 正在取词。这期间再空手来的不算：否则先冒出一扇空窗，取到的那扇随后才开。
    private var isFilling = false
    /// 自己开的选区。
    private(set) var region: RegionFlow?
    /// 挂在截图选区里的那张卡。同时只有一个选区，所以最多一张。
    private(set) var inline: RegionTranslation?
    /// 选区里的卡怎样念给旁白。
    var voice = RegionVoice()
    /// 在浏览器里打开网页。测试换成只记录的。
    var openLink: @MainActor (URL) -> Void = { NSWorkspace.shared.open($0) }
    /// 已关的窗与卡里还没停下的任务，停用要连它们一起等。
    private var leaving: [ObjectIdentifier: Task<Void, Never>] = [:]
    /// 开一扇窗。测试换成只记录、不显示的。
    var present: @MainActor (PanelModel, _ size: CGSize, _ cascade: Int, PanelEvents) -> any PanelSurface = { model, size, cascade, events in
        let controller = PanelController(model, size: size, events: events)
        controller.show(cascade: cascade)
        return controller
    }

    public init(context: ComponentContext) throws(ActionError) {
        preferences = try? context.service(.preferences)
        selection = try? context.service(.selection)
        accessories = try? context.service(.selectionAccessory)
        selectedText = try? context.service(.selectedText)
        permissions = try? context.service(.permissions)
        tools = .init(owner: context.owner, directory: try? context.service(.translationDirectory), preference: try? context.service(.routePreference),
                      clipboard: try? context.service(.clipboard), handoff: try? context.service(.handoff), reveal: try? context.service(.reveal),
                      isAutomatic: { [preferences] in PanelPreferences.load(preferences).autoTranslates ?? true })
        watch = permissions?.changes.observe { [weak self] in
            if let self, permissions?.isGranted(.accessibility) == true { clearAccessHint() }
        }
    }

    public func perform(_ call: Invocation) async throws(ActionError) -> Content {
        switch call.action {
        case "translate.shot": try await pickRegion()
        case "translate.image": try await hang(call)
        default:
            if isFilling, case .empty = call.input { return .empty }
            let (input, lacksAccess) = try await fill(call)
            // 空手来的回到刚才那扇；带着内容来的总是另开，不动别的窗里的字。
            if case .empty = input, let last = panels.last {
                last.model.lacksAccess = lacksAccess
                last.surface.bringForward()
                return .empty
            }
            let model = model(input, following: call.version, isFromOutside: call.source == .service || call.source == .intake)
            model.lacksAccess = lacksAccess
            model.stage = show(model)
            model.begin()
        }
        return .empty
    }
    /// 从快捷键、菜单空手来的，带上前台应用里选中的文字；没取到照旧是空的。搜索面板来的不取：键盘在它那里，⌘C 会落到自己头上。
    /// - Returns: `lacksAccess` 是因为没有权限没取，要在窗里写一行。
    private func fill(_ call: Invocation) async throws(ActionError) -> (input: Content, lacksAccess: Bool) {
        let settings = PanelPreferences.load(preferences)
        guard case .empty = call.input, call.source == .hotkey || call.source == .menu, settings.fillsSelection ?? true, let selectedText else { return (call.input, false) }
        if permissions?.isGranted(.accessibility) == false { return (.empty, settings.hidesAccessHint != true) }
        isFilling = true
        let text = await selectedText.read()
        isFilling = false
        // 取词要等一会儿，这期间可能停用了，不能再开窗。
        if Task.isCancelled || !tools.owner.isActive { throw .cancelled }
        return (text.map(Content.text) ?? .empty, false)
    }
    public func control(_ control: SessionControl, session: InvocationID) { if control == .reveal { region?.reveal() } }
    private func model(_ input: Content, following version: ContentVersion?, isFromOutside: Bool = false) -> PanelModel {
        let model = PanelModel(input, following: version, isFromOutside: isFromOutside, target: PanelPreferences.load(preferences).target ?? Languages.system(), tools: tools)
        model.openLink = openLink
        return model
    }

    // MARK: 选区

    private func pickRegion() async throws(ActionError) {
        guard let selection else { throw .missing(Capability.selection.id) }
        let region = RegionFlow(selection, voice: voice, read: { [unowned self] image, version throws(ActionError) in try await read(image, version) },
                                make: { [unowned self] in translation(of: $0, following: $1, on: $2) })
        self.region = region
        defer { self.region = nil }
        try await region.run()
    }
    private func hang(_ call: Invocation) async throws(ActionError) {
        guard case .image(let image) = call.input else { throw .notAccepted }
        guard let accessories, let version = call.version else { image.release(); throw .stale }
        let lines = try await read(image, version)
        if lines.isEmpty { throw .failed(.image, tr("没有文字")) }
        let mount = SlotMount(accessories, for: call), next = translation(of: lines, following: version, on: mount)
        mount.onEnd = { [weak next] in next?.end() }
        do throws(ActionError) { try next.begin() } catch { next.end(); throw error }
        inline = next
    }
    /// 图从这里起归它，用完即放。没有文字时为空。
    private func read(_ image: ImageRef, _ version: ContentVersion) async throws(ActionError) -> [TextLine] {
        defer { image.release() }
        guard let handoff = tools.handoff, let reader = handoff.actions(at: .pipeline, for: .image, target: nil).first(where: { $0.produces.contains(.lines) }) else { throw .missing(Self.reader) }
        guard case .lines(let lines) = try await handoff.perform(reader.id, at: .pipeline, input: .image(image), version: version, target: nil) else { throw .notAccepted }
        return lines.filter { !Segments.split($0.text).isEmpty }
    }
    private func translation(of lines: [TextLine], following version: ContentVersion, on mount: any RegionMount) -> RegionTranslation {
        RegionTranslation(model(.lines(lines), following: version), on: mount, voice: voice,
                          toWindow: { [unowned self] in inline = nil; return show($0) }, retire: { [weak self] in self?.inline = nil; self?.settle($0) })
    }

    // MARK: 窗口

    private func show(_ model: PanelModel) -> any PanelSurface {
        let id = ObjectIdentifier(model)
        // 用户答完就算，给没给由 `changes` 说。
        model.requestAccess = { [permissions] in Task { _ = try? await permissions?.request(.accessibility) } }
        model.hideAccessHint = { [weak self] in
            PanelPreferences.update(self?.preferences) { $0.hidesAccessHint = true }
            self?.clearAccessHint()
        }
        let surface = present(model, PanelPreferences.load(preferences).windowSize, panels.count, PanelEvents(
            onFront: { [weak self] in self?.bringLast(id) },
            onResize: { [weak self] size in PanelPreferences.update(self?.preferences) { $0.size = [size.width, size.height] } },
            onClose: { [weak self] in self?.retire(id) }))
        panels.append(Panel(model: model, surface: surface))
        return surface
    }
    private func clearAccessHint() { for panel in panels where panel.model.lacksAccess { panel.model.lacksAccess = false } }
    private func bringLast(_ id: ObjectIdentifier) {
        guard let at = panels.firstIndex(where: { ObjectIdentifier($0.model) == id }) else { return }
        panels.append(panels.remove(at: at))
    }
    private func retire(_ id: ObjectIdentifier) {
        guard let at = panels.firstIndex(where: { ObjectIdentifier($0.model) == id }) else { return }
        settle(panels.remove(at: at).model)
    }
    /// 收掉模型；还没停下的任务记着，停用时一起等。
    private func settle(_ model: PanelModel) {
        guard let task = model.close() else { return }
        let id = ObjectIdentifier(model)
        leaving[id] = Task { await task.value; leaving[id] = nil }
    }
    public func shutdown() async throws(ActionError) {
        // 选区里的不用管：停用先收回 Owner，附属卡当场撤下，自己开的选区随调用取消。
        for panel in panels { panel.surface.close() }
        for task in leaving.values { await task.value }
    }
}
