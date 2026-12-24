import AppKit
import Contracts
import LiveCapture
import Look
@testable import RecordCommon
import Testing
import ToolkitTestSupport

/// 不显示窗口，量的是真视图。
@MainActor @Suite struct 录制的界面 {
    private func names(_ view: NSView) -> [String] { view.keyStops.compactMap { ($0 as? NSButton)?.accessibilityLabel() } }
    private func texts(_ view: NSView) -> [String] { view.isHidden ? [] : ((view as? NSTextField).map { [$0.stringValue] } ?? []) + view.subviews.flatMap(texts) }
    private func press(_ view: NSView, _ name: String) { view.keyStops.compactMap { $0 as? NSButton }.first { $0.accessibilityLabel() == name }?.performClick(nil) }

    @Test func 时长的写法() {
        #expect(Duration.seconds(42).clockText == "00:42" && Duration.milliseconds(1999).clockText == "00:01" && Duration.seconds(600).clockText == "10:00" && Duration.seconds(3723).clockText == "1:02:03")
    }
    @Test func 控制条各种状态的内容与按钮() {
        var sent: [RecordBar.Command] = []
        let clock = SessionClock(elapsed: .seconds(42)), both = LiveAudio(system: "全部应用", microphone: "话筒"), bar = RecordBar(.init(.recording, clock: clock, audio: both)) { sent.append($0) }
        let screen = Offscreen.host(bar)
        #expect(names(bar) == ["暂停", "放弃", "停止"] && texts(bar) == ["00:42"] && screen.size.height == 44)
        #expect(screen.elements.compactMap(\.label).contains("系统声音：全部应用") && screen.elements.compactMap(\.label).contains("麦克风：话筒"))
        press(bar, "暂停"); press(bar, "放弃"); press(bar, "停止")
        #expect(sent == [.pause, .discard, .stop])
        bar.content = .init(.recording, clock: clock)
        #expect(!screen.elements.compactMap(\.label).contains { $0.contains("声音") || $0.contains("麦克风") })
        bar.content = .init(.paused, clock: clock, audio: both)
        #expect(names(bar) == ["放弃", "停止", "继续"] && texts(bar) == ["00:42", "已暂停"])
        bar.content = .init(.recording, clock: SessionClock(elapsed: .seconds(492)), minutes: 2)
        #expect(names(bar) == ["暂停", "停止"] && texts(bar) == ["08:12", "还能录约 2 分钟"])
        bar.content = .init(.reframed("窗口大小变了"), clock: clock)
        #expect(names(bar) == ["停止", "重新预览"] && texts(bar) == ["窗口大小变了，已暂停"])
        bar.content = .init(.recording, clock: SessionClock(elapsed: .seconds(12)), limit: .seconds(30))
        #expect(names(bar) == ["暂停", "放弃", "停止"] && texts(bar) == ["12 / 30 秒"])
    }
    /// 空闲与暂停时没有定时器。
    @Test func 时长自己走_只在录制中才有定时器() async throws {
        let bar = RecordBar(.init(.recording, clock: SessionClock(elapsed: .seconds(1), runningSince: .now))) { _ in }
        #expect(!bar.isTicking)   // 还没在窗口里
        let screen = Offscreen.host(bar)
        #expect(bar.isTicking && texts(bar) == ["00:01"])
        try await Task.sleep(for: .milliseconds(1000))
        #expect(await eventually { texts(bar) != ["00:01"] } && bar.isTicking)
        bar.content.phase = .paused; bar.content.clock.runningSince = nil
        #expect(!bar.isTicking)
        bar.content = .init(.recording, clock: SessionClock(runningSince: .now))
        #expect(bar.isTicking)
        bar.removeFromSuperview(); screen.window.contentView = nil
        #expect(!bar.isTicking)
    }
    @Test func 换了状态焦点还在同一个按钮上() {
        let bar = RecordBar(.init(.recording)) { _ in }, screen = Offscreen.host(bar)
        screen.window.makeFirstResponder(bar.keyStops.first { ($0 as? NSButton)?.accessibilityLabel() == "停止" })
        bar.content = .init(.paused)
        #expect((screen.window.firstResponder as? NSButton)?.accessibilityLabel() == "停止")
    }

    @Test func 播放条_没有声音就没有音量_拖动改位置() async throws {
        let rig = try WriterRig(), writer = try await rig.open()
        await rig.feed(0..<2)
        _ = try await writer.finish(at: .seconds(2))
        let player = ClipPlayer(try #require(LocalVideo(rig.url)), duration: .seconds(2)), silent = PlaybackBar(player, hasAudio: false), screen = Offscreen.host(silent, width: 900, height: 52)
        defer { player.close() }
        #expect(player.player.currentItem?.asset.referenceRestrictions == .forbidAll)
        #expect(names(silent).contains("播放") && !names(silent).contains("静音") && texts(silent) == ["00:00", "00:02"])
        let slider = try #require(silent.keyStops.compactMap { $0 as? NSSlider }.first)
        #expect(slider.accessibilityLabel() == "播放位置" && slider.maxValue == 2 && slider.frame.width > 600)
        slider.doubleValue = 1.5
        slider.sendAction(slider.action, to: slider.target)
        #expect(player.position == .milliseconds(1500) && texts(silent)[0] == "00:01" && !player.isPlaying)
        let loud = PlaybackBar(player, hasAudio: true)
        #expect(names(loud).contains("静音"))
        player.isMuted = true
        #expect(names(loud).contains("取消静音") && !names(loud).contains("静音"))
        withExtendedLifetime(screen) {}
    }

    @Test func 取段条_两头不越界_至多三十秒_播放头单独走() {
        let bar = TrimBar(duration: .seconds(80))
        var changes: [Range<Duration>] = [], seeks: [Duration] = []
        bar.onChange = { changes.append($0) }; bar.onSeek = { seeks.append($0) }
        #expect(bar.range == .zero..<(.seconds(30)))
        bar.move(.end, to: .seconds(50))
        #expect(bar.range == .seconds(20)..<(.seconds(50)))   // 另一头跟着走
        bar.move(.start, to: .seconds(45))
        #expect(bar.range == .seconds(45)..<(.seconds(50)))
        bar.move(.start, to: .seconds(60))
        #expect(bar.range == .milliseconds(49_900)..<(.seconds(50)))   // 至少 0.1 秒
        bar.move(.end, to: .seconds(200))
        #expect(bar.range == .seconds(50)..<(.seconds(80)))
        bar.move(.playhead, to: .seconds(-3))
        #expect(bar.playhead == .zero && seeks == [.zero] && changes.count == 4)
        let screen = Offscreen.host(bar, width: 600, height: 56), sliders = screen.elements.filter { $0.role == .slider }
        #expect(sliders.map(\.label) == ["起点", "终点", "播放位置"] && sliders.first?.value as? String == "50.0 秒")
    }

    @Test func 结果窗_三栏各就各位_画面按比例居中() {
        let stage = NSView(), side = NSView(), foot = NSView()
        side.widthAnchor.constraint(equalToConstant: 236).isActive = true
        let view = ResultView(title: "视频", detail: "1240 × 760，18.4 MB", stage: stage, ratio: 1240.0 / 760, foot: foot), screen = Offscreen.host(view, width: 900, height: 530)
        #expect(foot.frame == CGRect(x: 0, y: 478, width: 900, height: 52))
        #expect(stage.frame.width == 600 && stage.frame.height == 368 && stage.frame.midX == 450)
        view.buttons = [FloatingBarButton("放弃", symbol: "trash") {}, FloatingBarButton("保存…", height: 32) {}]
        screen.layOut(width: 900, height: 530)
        #expect(view.buttons[1].frame.maxX == 888 && view.buttons[1].frame.midY == 26 && view.buttons[1].frame.minX - view.buttons[0].frame.maxX == 10)
        view.toast = .init(.failure, "没有保存：磁盘已满", buttons: [.init("换个位置…", isPrimary: false) {}])
        screen.layOut(width: 900, height: 530)
        let strip = view.subviews.flatMap(\.subviews).compactMap { $0 as? StatusStrip }
        #expect(strip.count == 1 && strip[0].frame.height == 40 && abs(strip[0].frame.midX - 450) <= 1 && texts(strip[0]).contains("没有保存：磁盘已满"))
        #expect(view.stops.map { ($0 as? NSButton)?.accessibilityLabel() } == ["放弃", "保存…", "换个位置…"])
        let tall = ResultView(title: "动图", detail: "", stage: NSView(), ratio: 0.5, side: side, foot: NSView(), footHeight: 76)
        _ = Offscreen.host(tall, width: 900, height: 530)
        #expect(side.frame == CGRect(x: 664, y: 52, width: 236, height: 402))
        #expect(tall.subviews.isEmpty == false)
    }
}

/// 停下以后的「正在生成视频」。上屏那一步换成记下来。
@MainActor @Suite struct 正在生成视频的浮条 {
    private final class Log { var panels: [FloatingPanel] = [], closes = 0, delay = Duration.zero }
    private let log = Log(), bar = CGRect(x: 300, y: 200, width: 400, height: 44)
    private func finish(at place: CGRect?) -> Task<Void, Never> {
        Task { [log] in
            let start = ContinuousClock.now
            await RecordFinishing.show(at: place) { panel in
                log.delay = .now - start; log.panels.append(panel)
                panel.onClose = { log.closes += 1 }
            }
        }
    }
    @Test func 过一会儿还没完才说_摆在控制条原来的地方_完了就收() async throws {
        let task = finish(at: bar)
        #expect(await eventually { !log.panels.isEmpty } && log.delay >= .milliseconds(300))
        let panel = try #require(log.panels.first), strip = try #require(panel.contentView as? StatusStrip)
        #expect(strip.content.text == "正在生成视频" && strip.content.lead == .busy && strip.content.buttons.isEmpty)
        #expect(abs(panel.frame.midX - bar.midX) <= 1 && panel.frame.minY == bar.minY && panel.frame.height == bar.height && panel.frame.width < bar.width)
        #expect(!panel.isVisible && log.closes == 0)
        task.cancel()
        await task.value
        #expect(log.panels.count == 1 && log.closes == 1)
    }
    @Test func 一眨眼就完的不说() async {
        let task = finish(at: bar)
        for _ in 0..<20 { await Task.yield() }
        task.cancel()
        await task.value
        #expect(log.panels.isEmpty)
    }
    @Test func 控制条没显示过就不说() async {
        await finish(at: nil).value   // 说了就等不到头
        #expect(log.panels.isEmpty)
    }
}

/// 结果窗从不显示，只看按键落到哪里。
@MainActor @Suite struct 结果窗的按键 {
    private final class Log: ResultCommands {
        var calls: [String] = []
        func save() { calls.append("保存") }
        func togglePlay() { calls.append("播放") }
        func requestClose() { calls.append("关闭") }
    }
    private func key(_ code: UInt16, _ text: String, _ flags: NSEvent.ModifierFlags = [], isRepeat: Bool = false) -> NSEvent {
        NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0, context: nil, characters: text, charactersIgnoringModifiers: text, isARepeat: isRepeat, keyCode: code)!
    }
    @Test func 保存_播放_关闭_轮转() {
        let log = Log(), view = ResultView(title: "视频", detail: "", stage: NSView(), ratio: 1.6, foot: NSView())
        var pressed = 0
        view.buttons = [FloatingBarButton("放弃", symbol: "trash") { pressed += 1 }, FloatingBarButton("保存…", height: 32) {}]
        let window = ResultWindow(view, title: "视频", commands: log)
        #expect(!window.isVisible && !window.isRestorable && window.title == "视频")
        #expect(window.performKeyEquivalent(with: key(1, "s", .command)) && window.performKeyEquivalent(with: key(13, "w", .command)))
        window.sendEvent(key(49, " ")); window.sendEvent(key(49, " ", isRepeat: true)); window.sendEvent(key(53, "\u{1b}"))
        #expect(log.calls == ["保存", "关闭", "播放", "关闭"])
        #expect(!window.windowShouldClose(window) && log.calls.count == 5)   // 红灯也先问
        window.sendEvent(key(48, "\t"))
        #expect(window.firstResponder === view.stops[0])
        window.sendEvent(key(49, " ")); window.sendEvent(key(36, "\r"))   // 焦点在按钮上时是按下它
        #expect(pressed == 2 && log.calls.count == 5)
        window.sendEvent(key(48, "\t")); #expect(window.firstResponder === view.stops[1])
        window.sendEvent(key(48, "\t", .shift)); #expect(window.firstResponder === view.stops[0])
        window.close()
    }
    /// 鼠标一碰取段条或进度条，焦点就在它们上面。
    @Test func 焦点在取段条或滑块上_空格仍是播放() {
        let log = Log(), foot = NSView(), trim = TrimBar(duration: .seconds(40)), slider = NSSlider(value: 0, minValue: 0, maxValue: 1, target: nil, action: #selector(NSView.layout))
        foot.addSubview(trim); foot.addSubview(slider)
        let view = ResultView(title: "动图", detail: "", stage: NSView(), ratio: 1.6, foot: foot), window = ResultWindow(view, title: "动图", commands: log)
        for (index, control) in [trim, slider].enumerated() {
            #expect(window.makeFirstResponder(control) && window.firstResponder === control)
            window.sendEvent(key(49, " "))
            #expect(log.calls.count == index + 1 && log.calls.last == "播放")
        }
        window.close()
    }
}
