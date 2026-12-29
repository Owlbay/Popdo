import AppKit
import Carbon.HIToolbox
import Contracts
import Foundation
@testable import Popdo
import Synchronization
import Testing

/// 不看也不碰别的应用：问什么答什么，⌘C 只记一次数。
@MainActor private final class Desk: SelectionProbe {
    var isSecureInputOn = false, front: (pid: pid_t, isSelf: Bool)? = (42, false)
    /// nil 即对方一直不答。
    var answer: ProbedSelection? = .unknown
    private(set) var copies: [pid_t] = []
    /// 收到 ⌘C 时对方做什么。
    var onCopy: () -> Void = {}
    private var silent: [CheckedContinuation<Void, Never>] = []
    func selection(in pid: pid_t) async -> ProbedSelection {
        if let answer { return answer }
        await withCheckedContinuation { silent.append($0) }
        return .text("迟到的答案")
    }
    func copy(in pid: pid_t) { copies.append(pid); onCopy() }
    func speak() { silent.forEach { $0.resume() }; silent = [] }
}
/// 测试拨一下才走一下的时钟。
private final class ManualClock: Clock {
    struct Instant: InstantProtocol {
        var offset = Swift.Duration.zero
        func advanced(by duration: Swift.Duration) -> Self { Self(offset: offset + duration) }
        func duration(to other: Self) -> Swift.Duration { other.offset - offset }
        static func < (a: Self, b: Self) -> Bool { a.offset < b.offset }
    }
    private struct State { var now = Instant(), sleepers: [UUID: (until: Instant, wake: CheckedContinuation<Void, any Error>)] = [:] }
    private let state = Mutex(State())
    var now: Instant { state.withLock(\.now) }
    let minimumResolution = Duration.zero
    /// 正睡着的各自还要睡多久。
    var waits: [Duration] { state.withLock { state in state.sleepers.values.map { state.now.duration(to: $0.until) }.sorted() } }
    func sleep(until deadline: Instant, tolerance: Duration?) async throws {
        let id = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (wake: CheckedContinuation<Void, any Error>) in
                let isOver = state.withLock { state in
                    if Task.isCancelled || deadline <= state.now { return true }
                    state.sleepers[id] = (deadline, wake); return false
                }
                if isOver { wake.resume(with: Task.isCancelled ? .failure(CancellationError()) : .success(())) }
            }
        } onCancel: { state.withLock { $0.sleepers.removeValue(forKey: id) }?.wake.resume(throwing: CancellationError()) }
    }
    func advance(by duration: Duration) {
        let due = state.withLock { state in
            state.now = state.now.advanced(by: duration)
            let due = state.sleepers.filter { $0.value.until <= state.now }
            due.keys.forEach { state.sleepers[$0] = nil }
            return due.values.map(\.wake)
        }
        due.forEach { $0.resume() }
    }
}
/// 还原前有别人先写了剪贴板。
private final class Contested: BorrowedClipboard, @unchecked Sendable {
    let intrude: () -> Void
    init(_ pasteboard: NSPasteboard, intrude: @escaping () -> Void) { self.intrude = intrude; super.init(pasteboard) }
    override func restore(_ saved: Saved, ifStill count: Int) async -> Int? { intrude(); return await super.restore(saved, ifStill: count) }
}

/// 全部用替身：不发按键，不读别的应用，剪贴板是自己命名的私有的那块。
@MainActor @Suite(.serialized, .timeLimit(.minutes(1))) final class 取词测试 {
    private let desk = Desk(), clock = ManualClock(), permissions = NoPermissions()
    private nonisolated(unsafe) let pasteboard = NSPasteboard(name: .init("PopdoTests-\(UUID().uuidString)"))
    /// 借用结束时各收到什么。
    private var ended: [Int?] = [], watch: Contracts.Subscription?
    init() {
        permissions.granted = [.accessibility]
        put("原来的")
        desk.onCopy = { [unowned self] in put("默认复制的") }      // 不该发按键却发了时当场失败，不必等到超时
    }
    deinit { pasteboard.releaseGlobally() }

    private func make(_ board: BorrowedClipboard? = nil) -> SystemSelectedText {
        let source = SystemSelectedText(permissions: permissions, probe: desk, board: board ?? BorrowedClipboard(pasteboard), clock: clock)
        watch = source.observe { [unowned self, unowned source] in #expect(!source.isBorrowed); ended.append($0) }
        return source
    }
    private func put(_ text: String) { pasteboard.clearContents(); pasteboard.setString(text, forType: .string) }
    private var text: String? { pasteboard.string(forType: .string) }
    /// 一步步拨到读完，返回结果与发出 ⌘C 后走过的时间。
    private func finish(_ reading: Task<String?, Never>) async -> (text: String?, waited: Duration) {
        let start = clock.now, done = Mutex(false)
        let watch = Task { let text = await reading.value; done.withLock { $0 = true }; return text }
        while !done.withLock(\.self) {
            // 轮询每次睡 10 毫秒，别的时限不去碰。
            if clock.waits.first == .milliseconds(10) { clock.advance(by: .milliseconds(10)) }
            await Task.yield()
        }
        return (await watch.value, start.duration(to: clock.now))
    }

    // MARK: 辅助功能

    @Test func 辅助功能读到就用它_去掉首尾空白_不发按键也不碰剪贴板() async {
        desk.answer = .text("  rate limit\n")
        let count = pasteboard.changeCount
        #expect(await make().read() == "rate limit")
        #expect(desk.copies.isEmpty && pasteboard.changeCount == count && ended.isEmpty)
    }
    @Test func 选中的全是空白_当作没选中_不发按键() async {
        desk.answer = .text(" \n ")
        #expect(await make().read() == nil && desk.copies.isEmpty)
    }
    @Test func 原生文本框答没选中_不发按键() async {
        desk.answer = .nothing
        #expect(await make().read() == nil && desk.copies.isEmpty && ended.isEmpty)
    }
    @Test(arguments: ["AXTextField", "AXTextArea", "AXComboBox", "AXSearchField"]) func 只信原生文本框答的空(_ role: String) {
        #expect(SystemSelectionProbe.judge(role: role, selected: "") == .nothing)
        #expect(SystemSelectionProbe.judge(role: role, selected: nil) == .unknown)
        #expect(SystemSelectionProbe.judge(role: role, selected: "字") == .text("字"))
    }
    @Test(arguments: ["AXWebArea", "AXGroup", nil] as [String?]) func 别处答的空不可信(_ role: String?) {
        #expect(SystemSelectionProbe.judge(role: role, selected: "") == .unknown)
        #expect(SystemSelectionProbe.judge(role: role, selected: "字") == .text("字"))
    }
    @Test func 辅助功能四分之一秒不答_改用复制_迟到的答案不算() async {
        desk.answer = nil
        desk.onCopy = { [unowned self] in put("复制来的") }
        let source = make(), reading = Task { await source.read() }
        #expect(await eventually { clock.waits == [.milliseconds(250)] })
        clock.advance(by: .milliseconds(249))
        #expect(desk.copies.isEmpty)
        clock.advance(by: .milliseconds(1))
        #expect(await reading.value == "复制来的" && desk.copies == [42])
        desk.speak()
        #expect(text == "原来的")
    }

    // MARK: 不该取的时候

    @Test(arguments: ["没权限", "安全输入", "前台是自己", "没有前台"]) func 不问也不发按键(_ why: String) async {
        desk.answer = .text("不该读到")
        switch why {
        case "没权限": permissions.granted = []
        case "安全输入": desk.isSecureInputOn = true
        case "前台是自己": desk.front = (42, true)
        default: desk.front = nil
        }
        #expect(await make().read() == nil)
        desk.answer = .unknown
        #expect(await make().read() == nil && desk.copies.isEmpty && permissions.asked == 0)
        #expect(text == "原来的" && ended.isEmpty)
    }

    // MARK: 借剪贴板

    @Test func 读不到时只发一次_还原全部条目与类型() async throws {
        let first = NSPasteboardItem(), second = NSPasteboardItem(), custom = NSPasteboard.PasteboardType("com.example.popdo.custom"), old = NSPasteboard.PasteboardType("Popdo 旧式名称")
        first.setString("甲", forType: .string); first.setData(Data([1, 2, 3]), forType: .png); first.setData(Data(), forType: custom)
        second.setString("<b>乙</b>", forType: .html); second.setString("file:///tmp/popdo-none.txt", forType: .fileURL)
        pasteboard.clearContents(); pasteboard.writeObjects([first, second]); pasteboard.setData(Data([9]), forType: old)
        func contents() -> [[String: Data]] {
            (pasteboard.pasteboardItems ?? []).map { item in Dictionary(uniqueKeysWithValues: item.types.map { ($0.rawValue, item.data(forType: $0) ?? Data("读不到".utf8)) }) }
        }
        let before = contents()
        #expect(before.count == 2)
        let source = make()
        desk.onCopy = { [unowned self] in #expect(source.isBorrowed); put(" 选中的 ") }
        #expect(await source.read() == "选中的")
        #expect(desk.copies == [42] && contents() == before)
        #expect(ended == [pasteboard.changeCount] && !source.isBorrowed)
    }
    @Test func 原来是空的_还原成空的() async {
        pasteboard.clearContents()
        desk.onCopy = { [unowned self] in put("选中的") }
        #expect(await make().read() == "选中的")
        #expect(pasteboard.pasteboardItems?.isEmpty == true && ended == [pasteboard.changeCount])
    }
    @Test func 零点三秒计数没变_当作没选中_剪贴板没动过() async {
        desk.onCopy = {}
        let source = make(), count = pasteboard.changeCount
        let reading = Task { await source.read() }
        #expect(await eventually { !desk.copies.isEmpty })
        #expect(source.isBorrowed)
        let result = await finish(reading)
        #expect(result.text == nil && result.waited == .milliseconds(300))
        #expect(desk.copies == [42] && ended == [count] && pasteboard.changeCount == count && !source.isBorrowed)
    }
    /// 清空时计数就变了，内容随后才写上。
    @Test func 对方先清空后写字_等到字再还原() async {
        desk.onCopy = { [unowned self] in pasteboard.clearContents() }
        let source = make(), reading = Task { await source.read() }
        #expect(await eventually { clock.waits == [.milliseconds(10)] })
        #expect(source.isBorrowed && ended.isEmpty)
        pasteboard.setString("慢一步", forType: .string)
        #expect(await finish(reading).text == "慢一步")
        #expect(text == "原来的")
    }
    @Test func 复制来的没有文字_等满时限后还原() async {
        desk.onCopy = { [unowned self] in pasteboard.clearContents(); pasteboard.setData(Data([1]), forType: .png) }
        let source = make(), reading = Task { await source.read() }
        #expect(await eventually { !desk.copies.isEmpty })
        #expect(await finish(reading).text == nil)
        #expect(text == "原来的" && ended == [pasteboard.changeCount])
    }
    @Test func 还原前别人又写了_不还原() async {
        desk.onCopy = { [unowned self] in put("选中的") }
        let source = make(Contested(pasteboard) { [pasteboard] in pasteboard.clearContents(); pasteboard.setString("别人刚复制的", forType: .string) })
        #expect(await source.read() == "选中的")
        #expect(text == "别人刚复制的" && ended == [nil] && !source.isBorrowed)
    }
    @Test func 带文件引用的不当文字用_照样还原() async {
        desk.onCopy = { [unowned self] in
            let item = NSPasteboardItem()
            item.setString("file:///tmp/popdo-none.txt", forType: .fileURL); item.setString("popdo-none.txt", forType: .string)
            pasteboard.clearContents(); pasteboard.writeObjects([item])
        }
        #expect(await make().read() == nil)
        #expect(desk.copies == [42] && text == "原来的" && ended == [pasteboard.changeCount])
    }
    @Test(arguments: ["太大", "许诺的文件", "给不出数据", "系统不让读"]) func 存不全就不发按键(_ why: String) async {
        let item = NSPasteboardItem(), absent = Absent()
        var board: BorrowedClipboard?
        switch why {
        case "太大": item.setData(Data(count: BorrowedClipboard.limit), forType: .png); item.setString("多一点", forType: .string)
        case "许诺的文件": item.setString("public.png", forType: .init(NSFilePromiseReceiver.readableDraggedTypes[0]))
        case "给不出数据": item.setString("有字", forType: .string); item.setDataProvider(absent, forTypes: [.png])
        default: item.setString("有字", forType: .string); board = BorrowedClipboard(pasteboard) { false }
        }
        pasteboard.clearContents(); pasteboard.writeObjects([item])
        let count = pasteboard.changeCount
        #expect(await make(board).read() == nil)
        #expect(desk.copies.isEmpty && pasteboard.changeCount == count && ended.isEmpty)
    }
    @Test func 刚好到上限的存得下() async {
        pasteboard.clearContents(); pasteboard.setData(Data(count: BorrowedClipboard.limit), forType: .png)
        #expect(await BorrowedClipboard(pasteboard).save()?.items.first?.first?.data.count == BorrowedClipboard.limit)
    }

    // MARK: 先后

    @Test func 上一次没结束时再调_直接返回空() async {
        desk.onCopy = {}
        let source = make(), reading = Task { await source.read() }
        #expect(await eventually { !desk.copies.isEmpty })
        #expect(await source.read() == nil && desk.copies.count == 1)
        _ = await finish(reading)
        desk.answer = .text("第二次")
        #expect(await source.read() == "第二次")
    }
    @Test func 调用方中途取消_剪贴板照样还回去() async {
        desk.onCopy = {}
        let source = make(), reading = Task { await source.read() }
        #expect(await eventually { !desk.copies.isEmpty })
        reading.cancel()
        put("晚到的")
        _ = await finish(reading)
        #expect(text == "原来的" && !source.isBorrowed && ended == [pasteboard.changeCount])
    }

    // MARK: 接线

    @Test func 发的是一次只带命令键的C() throws {
        let events = SystemSelectionProbe.copyKeys()      // 只造，不发
        #expect(events.map(\.type) == [.keyDown, .keyUp] && events.allSatisfy { $0.flags == .maskCommand })
        let codes = Set(events.map { UInt16($0.getIntegerValueField(.keyboardEventKeycode)) })
        #expect(codes.count == 1)
        #expect(KeyCombo(try #require(codes.first), []).keyText == "C")
    }
    @Test func 正式装配登记了两个能力_是同一份() throws {
        let folder = temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let app = Composition(shell: RecordingShell(), defaults: try #require(UserDefaults(suiteName: folder.appending(path: "defaults").path)), dataFolder: folder, replacesSelectedText: false)
        let source = try #require(app.capabilities.service(.selectedText, for: app.ledger.host)), borrow = try #require(app.capabilities.service(.clipboardBorrow, for: app.ledger.host))
        #expect(source is SystemSelectedText && source === borrow)
    }
}
/// 许了类型却给不出数据，像已经退出的应用。
private final class Absent: NSObject, NSPasteboardItemDataProvider {
    func pasteboard(_ pasteboard: NSPasteboard?, item: NSPasteboardItem, provideDataForType type: NSPasteboard.PasteboardType) {}
}
