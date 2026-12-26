import AppKit
import Contracts
import Observation
import Words

/// 布局面板那扇窗在状态眼里的样子。测试换成不开窗的替身。
@MainActor protocol PanelSurface: AnyObject {
    /// 摆到这块可用区（CG 全局坐标）的右上角。
    func place(in area: CGRect)
    /// 显示并拿到键盘；已经开着就只拿回键盘。
    func show()
    /// 失去键盘就收起。请求权限时先关掉，否则说明窗一出来面板就没了。
    var closesOnResign: Bool { get set }
    /// 让旁白念一句。
    func announce(_ text: String)
    func close()
}

/// 布局面板（WIN-15）。打开时锁定一扇窗口，之后不换；选到哪格只画落点，执行经 `send` 交给组件。
/// 窗口关了没有通知可收，也不轮询：每次选格、执行之前核对一次。
@MainActor @Observable final class PanelModel {
    enum State: Equatable {
        case ready, sizeFixed, excluded
        /// 没有目标、窗口已经关了、或不该动它。
        case noWindow
        case needsPermission
    }
    enum Focus: Equatable { case tile(LayoutAction), button }
    enum Command: Equatable { case run(LayoutAction), allow, include, settings }
    enum Step { case left, right, up, down }
    static let columns = 7

    let window: ScreenTarget.Window?, app: AppIdentity?, icon: NSImage?
    private(set) var state = State.ready
    private(set) var isPortrait = false
    private(set) var enabled: Set<LayoutAction> = []
    private(set) var keys: [LayoutAction: KeyCombo] = [:]
    /// 键盘或指针选中的。打开时什么都不选：误按回车不该动窗口。
    private(set) var focus: Focus?

    private let owner: Owner, engine: LayoutEngine, shortcuts: (any Shortcuts)?
    private let settings: () -> LayoutSettings, send: (Command) -> Void, onClose: () -> Void
    @ObservationIgnored private var surface: (any PanelSurface)?
    @ObservationIgnored private var hold: Hold?
    @ObservationIgnored private var frontWatch: Subscription?
    @ObservationIgnored private var probe: Task<Void, Never>?
    /// 问到的结果；还没问到、对方没来得及回应时先当它能动，执行的那一步会再判。
    @ObservationIgnored private var verdict = Targeting.Verdict.movable
    @ObservationIgnored private var isPreviewing = false
    private var environment: LayoutEnvironment { engine.environment }

    init(window: ScreenTarget.Window?, owner: Owner, engine: LayoutEngine, shortcuts: (any Shortcuts)?,
         settings: @escaping () -> LayoutSettings, send: @escaping (Command) -> Void, onClose: @escaping () -> Void) {
        let environment = engine.environment
        self.window = window.flatMap { $0.processID == environment.ownProcess ? nil : $0 }
        self.owner = owner; self.engine = engine; self.shortcuts = shortcuts; self.settings = settings; self.send = send; self.onClose = onClose
        app = self.window.flatMap { environment.apps.identity(of: $0.processID) }
        icon = app?.bundleID.flatMap { environment.apps.installed($0)?.icon }
    }

    // MARK: 开与关

    func open() {
        // 从搜索打开时，原来的应用会重新到前台，那不算换了应用。
        let home = app ?? environment.apps.front
        frontWatch = environment.apps.onFrontChange { [weak self] in if $0 != home { self?.close() } }
        hold = owner.ledger.hold(label: tr("布局面板"), for: owner)
        refresh()
        let surface = environment.panel(self)
        self.surface = surface
        place()
        surface.show()
        inspect()
    }
    /// 怎么关的都走这里，可以重复叫。
    func close() {
        guard hold != nil else { return }
        hidePreview()
        environment.preview.close()
        frontWatch = nil
        hold?.release(); hold = nil
        let surface = surface
        self.surface = nil
        surface?.close()
        onClose()
    }
    /// 收起并等还没回来的查询。
    func finish() async { close(); await probe?.value; probe = nil }
    private var isOpen: Bool { hold != nil }

    /// 屏幕插拔、授权变了：从头再看一遍。
    func reload() { guard isOpen else { return }; refresh(); place(); inspect() }
    private func place() { if let area = display(of: frame)?.visible { surface?.place(in: area) } }

    // MARK: 状态

    private var frame: CGRect? { window.flatMap { environment.windows.info($0)?.frame } }
    /// 窗口所在的屏；没有窗口时是指针所在的那块。
    private func display(of frame: CGRect?) -> Display? {
        let pointer = environment.displays.pointer
        return environment.displays.layout().current(for: frame ?? CGRect(origin: pointer, size: .zero), pointer: pointer)
    }
    /// 重算一遍。只问窗口列表，不打扰对方应用，每次选格都可以叫。
    func refresh() {
        guard isOpen else { return }
        let frame = frame, settings = settings(), hasNeighbor = environment.displays.layout().displays.count > 1
        state = if !environment.windows.isTrusted { .needsPermission } else if frame == nil { .noWindow } else if settings.excludes(app) { .excluded } else {
            switch verdict { case .movable: .ready; case .sizeFixed: .sizeFixed; case .immovable, .notAWindow: .noWindow; case .untrusted: .needsPermission }
        }
        isPortrait = display(of: frame)?.isPortrait == true
        keys = Dictionary(uniqueKeysWithValues: LayoutAction.allCases.compactMap { action in shortcuts?.combo(for: action.id).map { (action, $0) } })
        enabled = []
        if let window, let frame, state == .ready || state == .sizeFixed {
            enabled = Set(LayoutAction.allCases.filter {
                if $0.displayStep != nil { return hasNeighbor }
                if $0 == .restore { return state == .ready && engine.canRestore(window, at: frame) }
                return state == .ready || !$0.needsResizing
            })
        }
        if case .tile(let action) = focus, !enabled.contains(action) { focus = nil }
        guard case .tile(let action) = focus, let window, let frame,
              let landing = engine.landing(of: action, for: window, at: frame, canResize: state == .ready, settings: settings) else { return hidePreview() }
        environment.preview.show(landing, below: nil)
        isPreviewing = true
    }
    private func hidePreview() { if isPreviewing { environment.preview.hide(); isPreviewing = false } }
    /// 在后台问一次对方这扇窗能不能动。
    private func inspect() {
        guard let window else { return }
        let system = environment.windows, displays = environment.displays.layout(), owner = owner, earlier = probe
        probe = Task { [weak self] in
            await earlier?.value
            let found = try? await owner.run(tr("查看窗口"), work: { Targeting.ask(system, window, displays: displays) }, commit: { $0 })
            guard let self, let found else { return }
            verdict = found
            refresh()
        }
    }

    // MARK: 旁白

    /// 一格的名字：动作名，绑了键的带上键。
    func spoken(_ action: LayoutAction) -> String {
        let title = action.title(isPortrait: isPortrait)
        return enabled.contains(action) ? keys[action].map { tr("\(title)，\($0.spokenText)") } ?? title : title
    }
    var buttonTitle: String {
        switch state {
        case .needsPermission: tr("去允许")
        case .excluded: tr("取消排除")
        case .ready, .sizeFixed, .noWindow: tr("窗口设置")
        }
    }
    private var spokenFocus: String? {
        switch focus {
        case .tile(let action): spoken(action)
        case .button: buttonTitle
        case nil: nil
        }
    }

    // MARK: 操作

    var chosen: LayoutAction? { if case .tile(let action) = focus { action } else { nil } }
    func hover(_ action: LayoutAction, _ isInside: Bool) {
        if isInside { focus(enabled.contains(action) ? .tile(action) : nil) } else if chosen == action { focus(nil) }   // 先进后出时别把新选中的清掉
    }
    private func focus(_ new: Focus?) { focus = new; refresh() }

    func run(_ action: LayoutAction) {
        refresh()
        if enabled.contains(action) { send(.run(action)) }
    }
    /// 头部右边的按钮。
    func pressButton() {
        switch state {
        case .needsPermission: send(.allow)
        case .excluded: send(.include)
        case .ready, .sizeFixed, .noWindow: send(.settings)
        }
    }
    /// 请求权限的前后。问着的时候面板留在原处。
    func setAsking(_ isAsking: Bool) {
        surface?.closesOnResign = !isAsking
        if !isAsking { reload(); surface?.show() }
    }

    /// - Returns: 是否已处理。
    func handle(_ keyCode: UInt16) -> Bool {
        // 键盘焦点不在格子上，旁白不会自己读出换到了哪里。
        let before = spokenFocus
        defer { if let now = spokenFocus, now != before { surface?.announce(now) } }
        switch keyCode {
        case 0x7B: move(.left)
        case 0x7C: move(.right)
        case 0x7D: move(.down)
        case 0x7E: move(.up)
        case 0x30: focus(focus == .button ? LayoutAction.allCases.first(where: enabled.contains).map(Focus.tile) ?? .button : .button)
        case 0x24, 0x4C, 0x31:
            switch focus {
            case .tile(let action): run(action)
            case .button: pressButton()
            case nil: if state == .needsPermission { pressButton() }   // 它是主按钮
            }
        case 0x35: close()
        default: return false
        }
        return true
    }
    /// 跳过变淡的格。左右照次序走、到行尾接下一行，上下取那一行里离得最近的，所以每一格都走得到。
    func move(_ step: Step) {
        refresh()
        let all = LayoutAction.allCases, columns = Self.columns
        guard let chosen, let at = all.firstIndex(of: chosen) else { return focus(all.first(where: enabled.contains).map(Focus.tile) ?? focus) }
        func nearest(_ rows: some Sequence<Int>) -> LayoutAction? {
            rows.lazy.compactMap { row in
                (0..<columns).filter { self.enabled.contains(all[row * columns + $0]) }.min { abs($0 - at % columns) < abs($1 - at % columns) }.map { all[row * columns + $0] }
            }.first
        }
        let next = switch step {
        case .left: all[..<at].last(where: enabled.contains)
        case .right: all[(at + 1)...].first(where: enabled.contains)
        case .up: nearest((0..<at / columns).reversed())
        case .down: nearest(at / columns + 1..<all.count / columns)
        }
        if let next { focus(.tile(next)) }
    }
}
