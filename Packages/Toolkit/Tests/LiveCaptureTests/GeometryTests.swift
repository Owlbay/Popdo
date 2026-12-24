import Contracts
import CoreMedia
import CoreVideo
@testable import LiveCapture
import StillCapture
import Synchronization
import Testing
import ToolkitTestSupport

@Suite struct 取景几何 {
    typealias G = FramingGeometry
    private let limit = CGRect(x: 0, y: 0, width: 200, height: 100)

    @Test func 输出取偶_超过上限才缩小() {
        let plain = LiveFrameSpec(fps: 60), small = LiveFrameSpec(fps: 10, maxLongEdge: 960)
        #expect(G.output(CGSize(width: 121, height: 81), scale: 2, plain) == LiveGeometry(width: 120, height: 80, scale: 2, fps: 60))
        #expect(G.output(CGSize(width: 1, height: 50), scale: 2, plain) == nil)
        #expect(G.output(CGSize(width: 2940, height: 1910), scale: 2, small) == LiveGeometry(width: 960, height: 624, scale: 2, fps: 10))
        #expect(G.output(CGSize(width: 960, height: 4), scale: 2, small) == LiveGeometry(width: 960, height: 4, scale: 2, fps: 10))
        #expect(G.output(CGSize(width: 9600, height: 4), scale: 2, small)?.height == 2)
    }
    @Test func 采集范围去掉奇数的一行一列() {
        let display = ScreenTarget.Display(id: 1, uuid: "屏", pixelWidth: 200, pixelHeight: 100, scale: 2), window = ScreenTarget.window(.init(number: 1, processID: 1))
        #expect(G.source(.region(CGRect(x: 21, y: 10, width: 121, height: 81), on: display), CGRect(x: 21, y: 10, width: 121, height: 81), scale: 2) == CGRect(x: 10.5, y: 5, width: 60, height: 40))
        #expect(G.source(.display(display), limit, scale: 2) == nil && G.source(window, CGRect(x: 5, y: 5, width: 100, height: 60), scale: 2) == nil)
        #expect(G.source(window, CGRect(x: 5, y: 5, width: 101, height: 60), scale: 2) == CGRect(x: 0, y: 0, width: 50, height: 30))
    }
    @Test func 拖出来的范围夹在屏内_翻边至少留一个像素() {
        #expect(G.span(from: CGPoint(x: 50, y: 60), to: CGPoint(x: -10, y: 20.4), in: limit) == CGRect(x: 0, y: 20, width: 50, height: 40))
        #expect(G.span(from: CGPoint(x: 5, y: 5), to: CGPoint(x: 5, y: 50), in: limit) == nil)
        let rect = CGRect(x: 20, y: 10, width: 40, height: 30)
        #expect(G.drag(rect, .edges([.left, .top]), by: CGPoint(x: 60, y: -50), in: limit) == CGRect(x: 60, y: 0, width: 20, height: 40))
        #expect(G.drag(rect, .edges(.right), by: CGPoint(x: -40, y: 9), in: limit) == CGRect(x: 20, y: 10, width: 1, height: 30))
        #expect(G.drag(rect, .inside, by: CGPoint(x: 500, y: -500), in: limit) == CGRect(x: 160, y: 0, width: 40, height: 30))
        #expect(G.resize(rect, -100, 100, in: limit) == CGRect(x: 20, y: 10, width: 1, height: 90))
        #expect(G.centered(in: limit) == CGRect(x: 50, y: 25, width: 100, height: 50))
    }
    @Test func 抓住边_角_里面() {
        let rect = CGRect(x: 20, y: 10, width: 80, height: 60)
        #expect(G.grip(at: CGPoint(x: 18, y: 8), on: rect, reach: 6) == .edges([.left, .top]))
        #expect(G.grip(at: CGPoint(x: 60, y: 73), on: rect, reach: 6) == .edges(.bottom))
        #expect(G.grip(at: CGPoint(x: 60, y: 40), on: rect, reach: 6) == .inside && G.grip(at: CGPoint(x: 120, y: 40), on: rect, reach: 6) == nil)
        #expect(G.grip(at: CGPoint(x: 24, y: 14), on: CGRect(x: 20, y: 10, width: 8, height: 8), reach: 6) == .inside)   // 很小也能整体拖
    }

    @Test(arguments: [CGRect(x: 200, y: 200, width: 600, height: 300), CGRect(x: 0, y: 0, width: 1280, height: 720), CGRect(x: 900, y: 600, width: 380, height: 120),
                      CGRect(x: 10, y: 40, width: 200, height: 660), CGRect(x: 600, y: 0, width: 20, height: 20), CGRect(x: -300, y: 500, width: 400, height: 400)], [false, true])
    func 条与牌子都在屏内_互不重叠(_ rect: CGRect, trails: Bool) {
        let room = CGRect(x: 0, y: 0, width: 1280, height: 720), bar = CGSize(width: trails ? 170 : 720, height: 44), badges = CGSize(width: 260, height: 26)
        let layout = G.layout(bar: bar, badges: badges, beside: rect, trails: trails, in: room)
        #expect(room.contains(layout.bar) && room.contains(layout.badges) && !layout.bar.intersects(layout.badges))
    }
    @Test func 平常的位置照画板() {
        let room = CGRect(x: 0, y: 0, width: 1280, height: 720), rect = CGRect(x: 200, y: 200, width: 600, height: 300), bar = CGSize(width: 500, height: 44), badges = CGSize(width: 260, height: 26)
        #expect(G.layout(bar: bar, badges: badges, beside: rect, trails: false, in: room) == .init(bar: CGRect(x: 200, y: 516, width: 500, height: 44), badges: CGRect(x: 200, y: 160, width: 260, height: 26)))
        #expect(G.layout(bar: bar, badges: badges, in: room) == .init(bar: CGRect(x: 390, y: 620, width: 500, height: 44), badges: CGRect(x: 510, y: 50, width: 260, height: 26)))
    }
    /// AppKit 坐标，左下原点。
    @Test func 控制条贴在外侧_放不下才压进来() {
        let area = CGRect(x: 0, y: 0, width: 1280, height: 680), size = CGSize(width: 300, height: 44), target = CGRect(x: 200, y: 300, width: 500, height: 200)
        #expect(G.panel(size, .below, of: target, in: area) == CGRect(x: 200, y: 236, width: 300, height: 44))
        #expect(G.panel(size, .trailing, of: target, in: area) == CGRect(x: 722, y: 458, width: 300, height: 44))
        #expect(G.panel(size, .trailing, of: target.offsetBy(dx: 400, dy: 0), in: area).maxX == 578)
        for anchor in [LiveAnchor.below, .trailing] {
            #expect(area.contains(G.panel(size, anchor, of: CGRect(x: 0, y: 0, width: 1280, height: 720), in: area)))
        }
    }
}

@Suite struct 帧管道 {
    private func frame(_ time: Double, _ status: LiveFrame.Status = .complete, width: CGFloat = 60) -> EngineFrame {
        EngineFrame(buffer: nil, time: CMTime(seconds: time, preferredTimescale: 1000), status: status, shape: .init(content: CGRect(x: 0, y: 0, width: width, height: 40), scale: 1))
    }
    private func pipe(_ tape: Tape, base: Duration = .zero, shape: EngineFrame.Shape? = nil, follows: Bool = true) -> (LivePipe, events: Events) {
        let events = Events()
        return (LivePipe(sink: tape, base: base, shape: shape, followsShape: follows) { event in events.list.withLock { $0.append(event) } }, events)
    }
    final class Events: Sendable {
        let list = Mutex<[LivePipe.Event]>([])
        var names: [String] { list.withLock { $0.map { switch $0 { case .arrived: "到了"; case .reframed: "变了"; case .stopped: "停了" } } } }
    }

    @Test func 首个完整帧是零点_之前的帧与声音都丢() {
        let tape = Tape(), (pipe, events) = pipe(tape)
        pipe.frame(frame(9, .idle))
        pipe.samples(EngineSamples(buffer: Sound.empty, time: CMTime(seconds: 9.5, preferredTimescale: 1000), source: .system))
        pipe.frame(frame(10)); #expect(pipe.admit()); pipe.frame(frame(10.5, .idle))
        pipe.samples(EngineSamples(buffer: Sound.empty, time: CMTime(seconds: 9.9, preferredTimescale: 1000), source: .microphone))   // 比首帧早的一段
        pipe.samples(EngineSamples(buffer: Sound.empty, time: CMTime(seconds: 11, preferredTimescale: 1000), source: .microphone))
        #expect(tape.times == [0, 0.5] && tape.sounds.withLock { $0.map(\.time) } == [1] && events.names == ["到了"])
        #expect(pipe.close() == .seconds(1))
    }
    @Test func 后一段接着前一段走_关上后一帧不送() {
        let tape = Tape(), (pipe, events) = pipe(tape, base: .seconds(5))
        pipe.frame(frame(100)); #expect(pipe.admit()); pipe.frame(frame(102))
        #expect(pipe.close() == .seconds(7))
        pipe.frame(frame(103)); pipe.stopped(.targetGone)
        for source in [LiveSource.system, .microphone] { pipe.samples(EngineSamples(buffer: Sound.empty, time: CMTime(seconds: 103, preferredTimescale: 1000), source: source)) }
        #expect(tape.times == [5, 7] && tape.heard.isEmpty && events.names == ["到了"])
    }
    @Test func 放行之前一帧不送_等着的只留最新一张_关上就不能再放行() {
        let tape = Tape(), (pipe, events) = pipe(tape)
        #expect(!pipe.admit())
        pipe.frame(frame(1)); pipe.frame(frame(1.5, .idle)); pipe.frame(frame(2))
        pipe.samples(EngineSamples(buffer: Sound.empty, time: CMTime(seconds: 2, preferredTimescale: 1000), source: .system))
        #expect(tape.times.isEmpty && tape.sounds.withLock { $0.isEmpty } && events.names == ["到了"])
        #expect(pipe.admit() && !pipe.admit())
        pipe.frame(frame(2.5))
        #expect(tape.times == [0, 0.5])

        let other = Tape(), (closed, told) = self.pipe(other, base: .seconds(3))
        closed.frame(frame(1))
        #expect(closed.close() == .seconds(3) && !closed.admit())
        // 等着放行时样子又变了，也算取景变了。
        let (changing, saw) = self.pipe(other)
        changing.frame(frame(1)); changing.frame(frame(2, width: 80))
        #expect(!changing.admit() && saw.names == ["到了", "变了"] && told.names == ["到了"] && other.times.isEmpty)
    }
    @Test func 取景变了不送那一帧_只报一次() {
        let shape = EngineFrame.Shape(content: CGRect(x: 0, y: 0, width: 60, height: 40), scale: 1)
        let tape = Tape(), (window, events) = pipe(tape, shape: shape)
        window.frame(frame(1, width: 80)); window.frame(frame(2, width: 80)); window.stopped(.targetGone)
        #expect(tape.times.isEmpty && events.names == ["变了"])
        // 屏幕不逐帧比。
        let other = Tape(), (display, _) = pipe(other, shape: shape, follows: false)
        display.frame(frame(1, width: 80)); #expect(display.admit())
        #expect(other.times == [0])
    }
    @Test func 时间换算不丢精度() {
        for time in [Duration.zero, .nanoseconds(1), .seconds(3601) + .milliseconds(17)] { #expect(Duration(CMTime(time)) == time) }
    }
}

@MainActor @Suite struct 假的采集 {
    @Test func 占用_暂停_结束与真的一样() async throws {
        let bench = Bench(), live = bench.addLiveCapture(), owner = Owner(component: "test", ledger: bench.ledger), service = live.service(for: owner)
        let call = Invocation(action: "a", source: .menu), first = try await service.prepare(Studio.plan(), for: call)
        #expect(await thrown { _ = try await service.prepare(Studio.plan(), for: call) } == .busy("test", call.id))
        live.begin()
        guard case .started(let session) = try await first.outcome() else { Issue.record("没有开始"); return }
        let tape = Tape(), fake = try #require(live.session)
        try await session.start(delivering: tape)
        fake.send(at: 1)
        await session.pause()
        #expect(!fake.send(at: 2) && tape.times == [0, 1] && live.occupancy != nil)
        fake.framingChanged = true
        #expect(await thrown { try await session.resume() } == .stale)
        #expect(await session.reconfirm() && session.state == .running)
        #expect(await session.stop() == session.ended() && live.occupancy == nil && !fake.send(at: 3))

        live.nextError = .needsPermission(.screenCapture)
        #expect(await thrown { _ = try await service.prepare(Studio.plan(), for: call) } == .needsPermission(.screenCapture))
        live.answer = .leave("gif")
        guard case .left(let item, _) = try await service.prepare(Studio.plan(), for: call).outcome() else { Issue.record("没有离开"); return }
        #expect(item == "gif" && live.occupancy == nil && live.plans.count == 2)
    }
}
