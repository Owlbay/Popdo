import AppKit
import Contracts
import LiveCapture
import Look
@testable import RecordCommon
import SwiftUI
import Testing
import ToolkitTestSupport

private let common = "Packages/Toolkit/Sources/Plugins/Record/Common"
/// 倒计时的几档与声音是实时采集、共用控件的字。
private let shared = [common, "Packages/Toolkit/Sources/Services/LiveCapture", "Packages/Toolkit/Sources/Shared/Look"]

/// 控制条、播放条、设置行，以及画不进图里的旁白名与错误。
@MainActor @Suite(.serialized, .enabled(if: Gallery.canDraw, "用 shots.sh 出图时才跑，拉长版还要传还没搬的目录")) struct 各语言出图 {
    /// 「warning」是系统给三角符号图片的默认名，图本身标了不念。
    private let made = ["甲甲", "乙乙", "丙丙", "warning"]
    private func list(_ lines: [String]) -> Offscreen {
        Offscreen.host(VStack(alignment: .leading, spacing: 4) { ForEach(Array(lines.enumerated()), id: \.offset) { Text(verbatim: $0.element) } }.padding(16).frame(width: 640, alignment: .leading))
    }
    private func bars() -> [RecordBar] {
        let clock = SessionClock(elapsed: .seconds(42)), audio = LiveAudio(system: "甲甲", microphone: "乙乙")
        return [RecordBar.Content(.recording, clock: clock, audio: audio), .init(.recording, clock: clock, minutes: 1), .init(.recording, clock: clock, minutes: 2),
                .init(.paused, clock: clock), .init(.reframed("丙丙"), clock: clock), .init(.recording, clock: SessionClock(elapsed: .seconds(12)), limit: .seconds(30))].map { RecordBar($0) { _ in } }
    }

    @Test func 控制条() throws {
        #expect(try Gallery.draw("RecordCommonTests-控制条", from: [common], made: made) {
            let stack = NSStackView(views: bars())
            stack.orientation = .vertical; stack.alignment = .leading; stack.edgeInsets = NSEdgeInsets(top: 12, left: 12, bottom: 12, right: 12)
            return Offscreen.host(stack)
        } == [])
    }
    @Test func 播放条与设置行() async throws {
        let rig = try WriterRig(), writer = try await rig.open()
        await rig.feed(0..<2)
        _ = try await writer.finish(at: .seconds(2))
        let player = ClipPlayer(try #require(LocalVideo(rig.url)), duration: .seconds(2))
        defer { player.close() }
        #expect(try Gallery.draw("RecordCommonTests-播放条", from: [common]) { Offscreen.host(PlaybackBar(player, hasAudio: true), width: 640, height: 52) } == [])
        let bench = Bench(plugin: "record", RecordControls.self)
        _ = bench.addLiveCapture()
        let context = bench.settingsContext(for: "record.controls")
        defer { context.close() }
        #expect(try Gallery.draw("RecordCommonTests-倒计时", from: shared) { Offscreen.host(CardGroup { CountdownRow(context) }, width: 588) } == [])
    }
    @Test func 清单() async throws {
        let rig = try WriterRig(), writer = try await rig.open()
        await rig.feed(0..<2)
        _ = try await writer.finish(at: .seconds(2))
        var lines: [String] = []
        func read(_ view: NSView) { lines += Offscreen.host(view).words }
        for bar in bars() { read(bar) }
        let player = ClipPlayer(try #require(LocalVideo(rig.url)), duration: .seconds(2))
        defer { player.close() }
        read(PlayerView(player.player)); read(PlaybackBar(player, hasAudio: true))
        player.isMuted = true; read(PlaybackBar(player, hasAudio: true))
        read(TrimBar(duration: .seconds(80)))
        read(ResultView(title: "甲甲", detail: "", stage: NSView(), ratio: 1.6, foot: NSView()))
        var panel: FloatingPanel?
        let finishing = Task { await RecordFinishing.show(at: CGRect(x: 0, y: 0, width: 400, height: 44)) { panel = $0 } }
        #expect(await eventually { panel != nil })
        lines.append((panel?.contentView as? StatusStrip)?.content.text ?? "")
        finishing.cancel(); await finishing.value
        let clip = Clip(id: UUID(), url: rig.url, startedAt: Date(timeIntervalSince1970: 0), width: 120, height: 80, elapsed: .seconds(2), bytes: 1, hasAudio: true, isWhole: false)
        lines.append(ClipWriter.Summary(isWhole: false, elapsed: .zero, written: 1, dropped: 0).gap(in: clip) ?? "")
        var whole = clip; whole.isWhole = true
        lines.append(ClipWriter.Summary(isWhole: true, elapsed: .zero, written: 1, dropped: 0, lostAudio: .seconds(1)).gap(in: whole) ?? "")
        for code in [ENOSPC, EIO] { if case .failed(_, let text) = ClipWriter.explain(NSError(domain: NSPOSIXErrorDomain, code: Int(code))) { lines.append(text) } }
        do { _ = try await ClipLibrary(rig.folder).finish(UUID()) } catch { if case .failed(_, let text) = error { lines.append(text) } }
        do { try await ClipLibrary.copy(clip, to: rig.folder.appending(path: "没有/这里.mp4")) } catch { if case .failed(_, let text) = error as? ActionError { lines.append(text) } }
        let empty = try WriterRig(), none = try await empty.open()
        do { _ = try await none.finish(at: .zero) } catch { if case .failed(_, let text) = error { lines.append(text) } }
        let prompts = FakePrompts()
        await prompts.service(for: Ledger().host).explain(.failed(.capture, "甲甲"))
        lines += prompts.asked.flatMap { $0.buttons.map(\.title) }
        let manifest = RecordControls.manifest
        lines += [manifest.title] + manifest.actions.map(\.title)
        var seen: Set<String> = []
        lines = lines.filter { !$0.isEmpty && seen.insert($0).inserted }
        #expect(try Gallery.draw("RecordCommonTests-清单", from: shared, made: made + ["POSIX"]) { list(lines) } == [])
    }
}
