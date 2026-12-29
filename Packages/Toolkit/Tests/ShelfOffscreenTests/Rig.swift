import AppKit
@testable import CaptureShelf
import Contracts
import Testing
import ToolkitTestSupport

/// 手动拨的钟。到期的在 `advance` 里当场执行。
@MainActor final class FakeTime {
    private var timers: [UUID: (due: Duration, body: @MainActor () -> Void)] = [:]
    private(set) var now = Duration.zero
    /// 还等着的延时任务各剩多久。
    var pending: [Duration] { timers.values.map { $0.due - now }.sorted() }
    func after(_ delay: Duration, _ body: @escaping @MainActor () -> Void) -> Subscription {
        let id = UUID()
        timers[id] = (now + delay, body)
        return Subscription { [weak self] in self?.timers[id] = nil }
    }
    func advance(_ delay: Duration) {
        let end = now + delay
        while let next = timers.filter({ $0.value.due <= end }).min(by: { $0.value.due < $1.value.due }) {
            now = next.value.due; timers[next.key] = nil
            next.value.body()
        }
        now = end
    }
}
/// 展示者的替身：记下收到的现状与原因。
@MainActor final class FakeShelf: ShelfPresenting {
    let style: ShelfStyle
    private(set) var scene: ShelfScene?, log: [String] = [], focuses = 0, isClosed = false
    init(_ style: ShelfStyle) { self.style = style }
    func update(_ scene: ShelfScene, _ change: ShelfChange) {
        #expect(!isClosed)
        self.scene = scene
        let what = switch change {
        case .arrived(_, let isAutomatic): isAutomatic ? "自动" : "主动"
        case .renewed: "重来"
        case .removed: "移除"
        case .evicted(let count): "挤掉 \(count)"
        case .cleared: "清空"
        case .expanded(let toNewest): toNewest ? "展开到最新" : "展开"
        case .collapsed: "收起"
        case .layout: "重摆"
        }
        log.append(what)
    }
    func focus() { focuses += 1 }
    func spot(of item: ShelfItem) -> CGRect? { nil }
    func close() { isClosed = true }
}
/// 会碰到屏幕、键盘、系统拖放的几下的替身：只记账，什么都不上屏，也不真的拖。
@MainActor final class FakeHands {
    /// 当作在屏幕上的窗口，和每次显示时要排在谁后面。
    private(set) var shown: [NSWindow] = [], belows: [Int?] = []
    private(set) var keyed: [NSWindow] = [], menus: [NSMenu] = [], said: [String] = []
    private(set) var lifts: [(item: NSDraggingItem, source: any NSDraggingSource)] = []
    /// 菜单「开着」时做什么。
    var onMenu: (NSMenu) -> Void = { _ in }
    var tellDialog: (@MainActor (Int?) -> Void)?
    /// 「减弱动态效果」开着。
    var isStill = true
    lazy var hands = ShelfHands(
        show: { [unowned self] panel, below in shown.removeAll { $0 === panel }; shown.append(panel); belows.append(below) },
        hide: { [unowned self] panel in shown.removeAll { $0 === panel } },
        takeKey: { [unowned self] in keyed.append($0) },
        lift: { [unowned self] item, _, _, source in lifts.append((item, source)) },
        popUp: { [unowned self] menu, _, _ in menus.append(menu); onMenu(menu) },
        say: { [unowned self] in said.append($0) },
        reducesMotion: { [unowned self] in isStill },
        watchDialogs: { [unowned self] tell in tellDialog = tell; return Subscription { [weak self] in self?.tellDialog = nil } })
}

/// 拖放架接上全部替身：屏幕、指针、时钟、样子是假的，编码与写文件是真的，写在临时目录里。
@MainActor final class Rig {
    static let id: ComponentID = "capture.shelf"
    static let main = ShelfScreen(id: 1, scale: 1, frame: CGRect(x: 0, y: 0, width: 800, height: 600), visible: CGRect(x: 0, y: 50, width: 800, height: 525))
    static let side = ShelfScreen(id: 2, scale: 1, frame: CGRect(x: 800, y: 0, width: 1000, height: 700), visible: CGRect(x: 800, y: 0, width: 1000, height: 700))
    let bench: Bench, fakes: HostFakes, time = FakeTime(), shelf: ShelfComponent
    var screens = [Rig.main, Rig.side], pointer = CGPoint(x: 10, y: 10), date = Date(timeIntervalSince1970: 1_800_000_000)
    private(set) var shelves: [FakeShelf] = []
    let screen = FakeHands()
    /// 真的样子，要 `isReal` 才有：卡片与把手，或晾衣绳。换样式时换成新的那个。
    private(set) var cards: ShelfCards?, rope: ShelfClothesline?
    /// 还在旁听指针的，和按没按着鼠标键。
    private(set) var listeners: [UUID: @MainActor () -> Void] = [:]
    var isPressed = false

    init(_ settings: (inout ShelfSettings) -> Void = { _ in }, without missing: Set<CapabilityID> = [], isReal: Bool = false, with others: [any Component.Type] = []) throws {
        _ = NSApplication.shared
        bench = Bench([PluginManifest(id: "capture", title: "截图", components: [ShelfComponent.manifest] + others.map { $0.manifest })], types: [ShelfComponent.self] + others, grace: .seconds(5))
        fakes = bench.addHostServices(without: missing)
        try bench.runtime.enable([Self.id])
        var chosen = ShelfSettings()
        settings(&chosen)
        try fakes.vault.preferences(Self.id, version: 1).save(chosen)
        shelf = try #require(try bench.runtime.activate(Self.id).0 as? ShelfComponent)
        shelf.environment = ShelfEnvironment(screens: { [unowned self] in screens }, pointer: { [unowned self] in pointer }, isPressed: { [unowned self] in isPressed }, watchMoves: { [unowned self] body in
                                                 let id = UUID()
                                                 listeners[id] = body
                                                 return Subscription { [weak self] in self?.listeners[id] = nil }
                                             }, date: { [unowned self] in date },
                                             uptime: { [time] in time.now }, after: { [time] in time.after($0, $1) }, hands: screen.hands,
                                             makePresenter: { [unowned self] style, shelf in
                                                 if isReal {
                                                     let made: ShelfFloat & ShelfPresenting = style == .clothesline ? ShelfClothesline(shelf) : ShelfCards(shelf)
                                                     cards = made as? ShelfCards; rope = made as? ShelfClothesline
                                                     return made
                                                 }
                                                 shelves.append(FakeShelf(style)); return shelves.last!
                                             })
    }
    /// 指针挪到这里，旁听的都收到。
    func move(to point: CGPoint) { pointer = point; listeners.values.forEach { $0() } }
    /// 改设置，像设置区那样通知活着的架子。
    func change(_ body: (inout ShelfSettings) -> Void) throws {
        var settings = shelf.settings
        body(&settings)
        try fakes.vault.preferences(Self.id, version: 1).save(settings)
        shelf.reload()
    }
    func image(_ width: Int = 200, _ height: Int = 100) throws -> ImageRef { try ImageRef(copying: TestImage.make(width: width, height: height), scale: 1, owner: bench.ledger.host) }
    /// 像来源那样交一张图，自己那份随即放掉。返回最新的一张。
    @discardableResult func add(_ width: Int = 200, _ height: Int = 100, from entry: EntryID = .captured, target: ScreenTarget? = nil) async throws -> ShelfItem {
        let image = try image(width, height); defer { image.release() }
        try await bench.run(ShelfComponent.add, from: entry, input: .image(image), target: target)
        return try #require(shelf.items.first)
    }
    /// 等到全部编码完。
    func settle() async { #expect(await eventually { shelf.items.allSatisfy { $0.png != nil } && entries.allSatisfy { !$0.contains("整理") } }) }
    var view: FakeShelf? { shelves.last.flatMap { $0.isClosed ? nil : $0 } }
    var scene: ShelfScene? { view?.scene }
    /// 看得到缩略图。
    var isOpen: Bool { scene.map { $0.isVisible && $0.isExpanded } ?? false }
    var entries: [String] { bench.ledger.entries(of: Self.id).map(\.label) }
    /// 缓存目录里的全部文件，写成「子目录/文件名」的后半段。
    var files: [URL] {
        (fakes.folders.existing(.cache, of: Self.id).map { FileManager.default.enumerator(at: $0, includingPropertiesForKeys: nil)?.allObjects as? [URL] ?? [] } ?? []).filter { !$0.hasDirectoryPath }
    }
    /// 缓存目录是空的，连空的子目录也没有。
    var isClean: Bool { fakes.folders.existing(.cache, of: Self.id).map { ShelfFiles.children(of: $0).isEmpty } ?? true }
    static func target(_ screen: ShelfScreen) -> ScreenTarget {
        .region(CGRect(x: 0, y: 0, width: 50, height: 50), on: .init(id: screen.id, uuid: "TEST", pixelWidth: Int(screen.frame.width), pixelHeight: Int(screen.frame.height), scale: 1))
    }
}
