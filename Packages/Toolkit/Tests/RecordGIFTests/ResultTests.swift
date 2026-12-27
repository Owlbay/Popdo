import AppKit
import Contracts
import Foundation
import LiveCapture
@testable import RecordCommon
@testable import RecordGIF
import Testing
import ToolkitTestSupport

@MainActor @Suite struct 动图窗 {
    private let rig: Rig
    init() throws { rig = try Rig() }

    // MARK: 从视频来

    /// 完成标准 2：没有录屏权限、没有录屏组件，仍可从文件转换。走的是真实的路由。
    @Test func 没有录屏权限也能转_原视频一个字节不动_不占席位() async throws {
        rig.bench.permissions.granted = []
        let url = try await rig.movie(), before = try Data(contentsOf: url)
        #expect(try await rig.drop(url).isSuccess)
        let result = try #require(rig.results.first)
        #expect(rig.bench.permissions.asked.isEmpty && rig.live.plans.isEmpty && rig.clips.isEmpty && rig.bench.router.sessions.isEmpty)
        #expect(result.view?.texts.contains("演示.mp4") == true && result.view?.texts.contains("00:02") == true && result.names == ["保存…", "尺寸", "每秒", "循环", "一次", "播放"])
        #expect(rig.component.unsaved.isEmpty && !result.isUnsaved)
        #expect(result.player?.player.currentItem?.asset.referenceRestrictions == .forbidAll)   // 播放与取帧同样不跟外部引用
        try await result.saveNow()
        #expect(result.view?.texts.contains("已保存") == true && rig.saved.count == 1)
        let window = result.headless!
        result.requestClose()
        #expect(await eventually { window.isClosed && rig.results.isEmpty } && rig.asked.isEmpty)
        #expect(try Data(contentsOf: url) == before)
        await #expect(throws: ActionError.needsPermission(.screenCapture)) { try await rig.bench.router.start(Invocation(action: RecordGIF.start, source: .menu)).value.get() }
    }
    @Test func 菜单里打开_只列影片_取消就算了() async throws {
        let cancelled = try await rig.bench.router.start(Invocation(action: RecordGIF.openFile, source: .menu)).value
        guard cancelled.error == .cancelled, case .file(["public.movie"])? = rig.fakes.files.picks.first?.kind else { Issue.record("选取不对"); return }
        #expect(rig.results.isEmpty && rig.asked.isEmpty)
    }
    @Test func 英文的打不开_标题每个实词大写() async {
        await #expect(processExitsWith: .success) {
            setenv("POPDO_LANGUAGE", "en", 1)
            try await Task { @MainActor in
                let rig = try Rig(), bad = rig.desk.appending(path: "a.mov")
                try FileManager.default.createDirectory(at: rig.desk, withIntermediateDirectories: true)
                try Data("x".utf8).write(to: bad)
                _ = try await rig.drop(bad)
                #expect(rig.fakes.prompts.asked.first?.title == "Couldn’t Open “a.mov”")
            }.value
        }
    }
    @Test func 打不开_问要不要换一个() async throws {
        let bad = rig.desk.appending(path: "坏的.mov"), good = try await rig.movie()
        try Data("不是视频".utf8).write(to: bad)
        #expect(try await rig.drop(bad).error == .cancelled)
        let question = rig.fakes.prompts.asked[0]
        #expect(question.icon?.tone == .failure && question.buttons.map(\.role) == [.cancel, .primary])
        #expect(question.title == "打不开「坏的.mov」" && question.detail == "文件损坏或格式不支持。" && question.buttons.map(\.title) == ["取消", "换一个视频…"] && rig.results.isEmpty)
        rig.press("again", on: "打不开「坏的.mov」")
        rig.fakes.files.onPick = { _ in good }
        #expect(try await rig.drop(bad).isSuccess)
        #expect(rig.results.count == 1 && FileManager.default.fileExists(atPath: bad.path))
    }
    /// XFR-04、XFR-05：对方返回后随时会删它那份。
    @Test func 录屏交来的_留一份自己的_对方删了照样能导() async throws {
        let url = try await rig.movie("clip.mp4")
        #expect(try await rig.hand(url).isSuccess)
        try FileManager.default.removeItem(at: url)
        let result = try #require(rig.results.first)
        #expect(result.view?.texts.contains("动图") == true && result.names.first == "放弃" && rig.clips.count == 1 && rig.component.unsaved.map(\.title) == ["动图"])
        try await result.saveNow()
        #expect(Decoded(try Data(contentsOf: rig.fakes.files.saved[0]))?.count == 20)
        await result.discard()
        #expect(rig.clips.isEmpty && rig.bench.ledger.entries().isEmpty)
    }
    @Test func 交来的打不开_照实抛给对方_不留东西() async throws {
        try FileManager.default.createDirectory(at: rig.desk, withIntermediateDirectories: true)
        let bad = rig.desk.appending(path: "clip.mp4")
        try Data("坏".utf8).write(to: bad)
        #expect(try await rig.hand(bad).error == .failed(.capture, "视频打不开"))
        #expect(rig.clips.isEmpty && rig.asked.isEmpty)
    }
    /// 完成标准 4。
    @Test func 转换的时候别处的录制停了_不受影响() async throws {
        let url = try await rig.movie(seconds: 10)
        _ = try await rig.drop(url)
        let result = rig.results[0], recording = try await rig.record(1), other = Task { try await result.saveNow() }
        #expect(await soon { if case .writing = result.export { true } else { false } } || rig.saved.count == 1)
        rig.session.end(.locked)
        _ = await recording.value
        try await other.value
        #expect(Decoded(try Data(contentsOf: result.savedURL!))?.count == 100)
    }

    // MARK: 选

    @Test func 尺寸只列不比源大的() async throws {
        for (size, edges, first) in [((1240, 760), [960, 640, 480], "960 × 588"), ((800, 600), [800, 640, 480], "800 × 600"), ((640, 360), [640, 480], "640 × 360"), ((300, 400), [400], "300 × 400")] {
            _ = try await rig.drop(try await rig.movie("\(first).mp4", size, seconds: 0.5))
            let panel = try #require(rig.results.last?.panel)
            #expect(panel.edges == edges)
            panel.press("尺寸")
            let offered = panel.buttons.compactMap { $0 as? GIFControl }.first { !$0.offered.isEmpty }?.offered ?? []
            #expect(offered.count == edges.count && offered.first?.title == first && offered.map(\.isOn) == [true] + Array(repeating: false, count: edges.count - 1))
        }
    }
    @Test func 改了参数_下次沿用_导出照它来() async throws {
        let url = try await rig.movie("大.mp4", (800, 600), seconds: 1)
        _ = try await rig.drop(url)
        let result = rig.results[0], panel = result.panel!
        func offer(_ name: String) -> [(title: String, isOn: Bool, run: () -> Void)] { panel.press(name); return panel.buttons.compactMap { $0 as? GIFControl }.first { $0.accessibilityLabel() == name }!.offered }
        #expect(offer("每秒").map(\.title) == ["5 帧", "10 帧", "15 帧"] && offer("每秒").map(\.isOn) == [false, true, false])
        offer("尺寸")[2].run(); offer("每秒")[0].run(); panel.press("一次")
        #expect(result.options == GIFOptions(longEdge: 480, fps: 5, loops: false) && offer("尺寸").map(\.isOn) == [false, false, true])
        try await result.saveNow()
        let gif = try #require(Decoded(try Data(contentsOf: rig.fakes.files.saved[0])))
        #expect((gif.width, gif.height, gif.count, gif.loops) == (480, 360, 5, nil) && gif.delays[0] == 0.2)
        _ = try await rig.drop(url)
        #expect(rig.results[1].options == result.options)
        // 重开组件以后也记得。
        try await rig.bench.runtime.disable([rig.id]); try rig.bench.runtime.enable([rig.id])
        _ = try await rig.drop(url)
        #expect(rig.results[0].options == GIFOptions(longEdge: 480, fps: 5, loops: false))
    }
    /// 源不比某一档大时选「原大小」，不能把以后的都改小。
    @Test func 小视频上选原大小_不影响以后的大视频() async throws {
        _ = try await rig.drop(try await rig.movie("小.mp4", (300, 200), seconds: 0.5))
        let panel = rig.results[0].panel!
        panel.press("尺寸")
        panel.buttons.compactMap { $0 as? GIFControl }[0].offered[0].run()
        #expect(rig.results[0].options.longEdge == 480)
    }
    @Test func 长视频默认取开头30秒_拖动时跟着写时长() async throws {
        _ = try await rig.drop(try await rig.movie("长.mp4", seconds: 60))
        let result = rig.results[0], foot = result.foot!
        #expect(result.range == .zero..<Duration.seconds(30) && foot.texts.contains("30.0 秒") && foot.texts.contains("最长 30 秒"))
        foot.trim.move(.end, to: .seconds(12))
        #expect(result.range == .zero..<Duration.seconds(12) && foot.texts.contains("12.0 秒") && result.player!.position < .seconds(12) && result.player!.position > .seconds(11.9))
        foot.trim.move(.start, to: .seconds(5))
        #expect(result.range == .seconds(5)..<Duration.seconds(12) && result.player!.position == .seconds(5))
        foot.trim.move(.end, to: .seconds(50))
        #expect(result.range == .seconds(20)..<Duration.seconds(50))   // 至多 30 秒，另一头跟着走
        foot.trim.move(.end, to: .seconds(20.1))
        #expect(result.range.upperBound - result.range.lowerBound == .milliseconds(500))
    }
    @Test func 短的不写最长30秒() async throws {
        let result = try await rig.finished(2)
        #expect(!result.foot!.texts.contains("最长 30 秒") && result.view?.texts.contains("动图") == true && result.names == ["放弃", "保存…", "尺寸", "每秒", "循环", "一次", "播放"])
    }
    @Test func 预估停手才算_改了就清空() async throws {
        let result = try await rig.finished()
        #expect(result.panel?.size == "")
        #expect(await result.estimated())
        result.panel?.press("一次")
        #expect(result.panel?.size == "")
        #expect(await result.estimated())
        try await result.saveNow()
        #expect(result.panel?.size.isEmpty == false && result.panel?.size.hasPrefix("约") == false)   // 存好了写实际的
    }
    @Test func 播放只放选中的一段_循环从头来_只放一次就停在终点() async throws {
        _ = try await rig.drop(try await rig.movie(seconds: 3))
        let result = rig.results[0]
        result.foot!.trim.move(.end, to: .seconds(1)); result.foot!.trim.move(.start, to: .seconds(0.5))
        result.togglePlay()
        #expect(result.foot?.names.contains("暂停") == true && result.player?.isPlaying == true && result.player?.isMuted == true)
        var isOver = false
        for _ in 0..<60 { try await Task.sleep(for: .milliseconds(20)); if result.player!.position > .seconds(1.2) { isOver = true } }
        #expect(!isOver && result.foot?.isPlaying == true)
        result.panel?.press("一次")
        #expect(await soon { result.foot?.isPlaying == false } && result.player?.isPlaying == false)
        result.togglePlay()
        #expect(result.player!.position < .seconds(0.9))   // 再按从起点来
        result.togglePlay()
        #expect(result.player?.isPlaying == false)
    }
    @Test func 录满整段的也能循环() async throws {
        let result = try await rig.finished(0.6)
        result.togglePlay()
        try await Task.sleep(for: .seconds(1.6))
        #expect(result.foot?.isPlaying == true && result.player?.isPlaying == true)
    }

    // MARK: 导出

    @Test func 导出中_上半面板和底部都不能动_可以取消_不留半成品_再导一次() async throws {
        _ = try await rig.drop(try await rig.movie("长.mp4", (640, 360), seconds: 20))
        let result = rig.results[0], window = result.headless!, task = Task { try await result.saveNow() }
        #expect(await soon { if case .writing(let part) = result.export { part > 0 } else { false } })
        #expect(result.names == ["取消"] && result.view?.texts.contains { $0.hasSuffix("%") } == true && result.foot?.hitTest(CGPoint(x: 100, y: 38)) == nil)
        result.togglePlay()
        #expect(result.player?.isPlaying == false)
        result.requestClose()
        #expect(!window.isClosed && rig.asked.isEmpty)
        #expect(rig.bench.ledger.entries().contains { $0.label == "正在导出动图" })
        result.view?.press("取消")
        await #expect(throws: ActionError.cancelled) { try await task.value }
        #expect(await eventually { rig.saved.isEmpty } && result.names == ["保存…", "尺寸", "每秒", "循环", "一次", "播放"] && result.view?.toast == nil)
        #expect(!rig.bench.ledger.entries().contains { $0.label == "正在导出动图" })
        try await result.saveNow()
        #expect(try rig.saved.count == 1 && Decoded(Data(contentsOf: result.savedURL!))?.count == 200)
    }
    @Test func 存好了_窗口留着_关窗才删暂存() async throws {
        let result = try await rig.finished(), window = result.headless!
        #expect(result.name.wholeMatch(of: /动图 \d\d-\d\d \d\d\.\d\d\.gif/) != nil && rig.bench.ledger.entries().map(\.label).contains("未保存的录制"))
        try await result.saveNow()
        #expect(result.names.prefix(2) == ["保存…", "在访达中显示"] && rig.component.unsaved.isEmpty && !window.isClosed && rig.clips.count == 1)
        #expect(await soon { rig.bench.ledger.entries().isEmpty })   // 预估与缩略图收尾要一会儿
        result.view?.press("在访达中显示")
        #expect(rig.fakes.files.revealed == [[result.savedURL!]])
        result.requestClose()
        #expect(await eventually { window.isClosed && rig.clips.isEmpty } && rig.asked.isEmpty && rig.saved.count == 1)
    }
    @Test func 写不进那个文件夹_照旧说没有保存和原因() async throws {
        let result = try await rig.finished()
        rig.fakes.files.error = .failed(.file, "存不到这里，换个文件夹")
        try? await result.saveNow()
        #expect(result.view?.texts.contains("没有保存：存不到这里，换个文件夹") == true && result.names.contains("换个位置…"))
    }
    @Test func 磁盘已满_片段还在_可以重试() async throws {
        let result = try await rig.finished()
        #expect(await result.estimated())
        rig.pressure.setFree(10)
        await #expect(throws: ActionError.failed(.diskFull, "磁盘已满")) { try await result.saveNow() }
        #expect(result.view?.texts.contains("没有保存：磁盘已满") == true && result.names.prefix(3) == ["放弃", "重试", "换个位置…"] && rig.saved.isEmpty && rig.component.unsaved.count == 1)
        rig.pressure.setFree(.max)
        result.view?.press("重试")
        #expect(await soon { result.savedURL != nil && result.export == .none } && result.names.first == "保存…")
    }
    /// LIT-03、完成标准 4。
    @Test func 同时只导一个_后来的说清在等什么_轮到就接着导_等的时候也能取消() async throws {
        let url = try await rig.movie("长.mp4", (640, 360), seconds: 20)
        for _ in 0..<3 { _ = try await rig.drop(url) }
        let (first, second, third) = (rig.results[0], rig.results[1], rig.results[2])
        var number = 0, most = 0
        let place = rig.fakes.files.folder
        rig.fakes.files.onSave = { _ in number += 1; return place.appending(path: "\(number).gif") }
        let one = Task { try await first.saveNow() }
        #expect(await soon { if case .writing(let part) = first.export { part > 0 } else { false } })
        let two = Task { try await second.saveNow() }, three = Task { try await third.saveNow() }
        #expect(await soon { second.export == .waiting && third.export == .waiting })
        #expect(second.view?.texts.contains("另一个动图正在导出") == true && second.names == ["取消"])
        third.view?.press("取消")
        await #expect(throws: ActionError.cancelled) { try await three.value }
        let watch = Task { while !Task.isCancelled { most = max(most, rig.results.count { if case .writing(let part) = $0.export { part > 0 && part < 1 } else { false } }); try? await Task.sleep(for: .milliseconds(2)) } }
        try await one.value; try await two.value
        watch.cancel()
        #expect(try most == 1 && rig.saved.sorted() == ["1.gif", "2.gif"] && Decoded(Data(contentsOf: second.savedURL!))?.count == 200)
    }
    @Test func 不保存就关要先问_三个答案() async throws {
        let result = try await rig.finished(), window = result.headless!
        result.requestClose()
        #expect(await eventually { rig.asked == ["保存这段录制？"] })
        #expect(rig.fakes.prompts.asked[0].detail == "不保存就会丢失。" && rig.fakes.prompts.asked[0].buttons.map(\.title) == ["不保存", "取消", "保存…"])
        try await Task.sleep(for: .milliseconds(20))
        #expect(!window.isClosed && rig.clips.count == 1)   // 取消
        rig.press("save", on: "保存这段录制？")
        result.requestClose()
        #expect(await soon { window.isClosed && rig.clips.isEmpty } && rig.saved.count == 1)
        let other = try await rig.finished()
        rig.press("discard", on: "放弃这段录制？")
        other.view?.press("放弃")
        #expect(await eventually { rig.clips.isEmpty && rig.results.isEmpty })
    }
    @Test func 导出中停用_停下来_不留半成品_原视频还在() async throws {
        let url = try await rig.movie("长.mp4", (640, 360), seconds: 20)
        _ = try await rig.drop(url)
        let result = rig.results[0], window = result.headless!, task = Task { try await result.saveNow() }
        #expect(await soon { if case .writing(let part) = result.export { part > 0 } else { false } })
        try await rig.bench.runtime.disable([rig.id])
        #expect((try? await task.value) == nil && window.isClosed && rig.saved.isEmpty && rig.bench.ledger.entries().isEmpty && FileManager.default.fileExists(atPath: url.path))
    }
}
