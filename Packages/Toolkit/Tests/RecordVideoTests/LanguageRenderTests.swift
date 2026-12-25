import AppKit
import Contracts
import CoreMedia
import Foundation
import LiveCapture
import Look
@testable import RecordCommon
@testable import RecordVideo
import SwiftUI
import Testing
import ToolkitTestSupport

private let video = "Packages/Toolkit/Sources/Plugins/Record/Video"
private let parts = [video, "Packages/Toolkit/Sources/Plugins/Record/Common", "Packages/Toolkit/Sources/Services/LiveCapture", "Packages/Toolkit/Sources/Shared/Look"]
/// 「转成动图」是动图组件的字，这里照它各语言的样子造，好看出按钮挤不挤。
private let convert = ProcessInfo.processInfo.environment["POPDO_LANGUAGE"] == "en" ? "Convert to GIF" : "转成动图"

/// 结果窗、功能页的两行，以及画不进图里的询问与清单。
@MainActor @Suite(.serialized, .enabled(if: Gallery.canDraw, "用 shots.sh 出图时才跑，拉长版还要传还没搬的目录")) struct 各语言出图 {
    private let rig: Rig
    init() throws { rig = try Rig() }

    private func list(_ lines: [String]) -> Offscreen {
        var seen: Set<String> = []
        let lines = lines.filter { !$0.isEmpty && seen.insert($0).inserted }
        return Offscreen.host(VStack(alignment: .leading, spacing: 4) { ForEach(Array(lines.enumerated()), id: \.offset) { Text(verbatim: $0.element) } }.padding(16).frame(width: 640, alignment: .leading))
    }
    private func ask(_ question: Question) -> [String] { [question.title, question.detail ?? "", question.buttons.map(\.title).joined(separator: " ／ ")] }
    /// 尺寸与大小写死，两次画出来才比得了。
    private func shown() async throws -> VideoResult {
        let real = try await rig.finished()
        var clip = real.clip
        clip.width = 3840; clip.height = 2160; clip.bytes = 18_400_000; clip.elapsed = .seconds(42); clip.startedAt = Date(timeIntervalSince1970: 0)
        rig.handoff.offers[.resultPanel] = [ActionDescriptor(id: "record.gif.convert", title: convert, symbol: "photo.stack", accepts: [.video, .file])]
        let owner = rig.bench.ledger.host
        let result = VideoResult(clip, ContentSource(), try rig.library, owner, files: rig.fakes.files.service(for: owner), prompts: rig.fakes.prompts.service(for: owner), handoff: rig.handoff) { _ in }
        result.show()
        return result
    }

    @Test func 结果窗() async throws {
        func draw(_ name: String, _ result: VideoResult) throws {
            for (suffix, size) in [("", CGSize(width: 900, height: 530)), ("-最窄", CGSize(width: 640, height: 420))] {
                #expect(try Gallery.draw("RecordVideoTests-结果窗\(name)\(suffix)", from: parts, made: [convert, "MB", "warning", "selected"]) { Offscreen.host(try #require(result.view), width: size.width, height: size.height) } == [])
            }
        }
        try draw("", try await shown())
        let gap = try await shown()
        var cut = gap.clip
        cut.isWhole = false
        gap.view?.toast = .init(.warning, ClipWriter.Summary(isWhole: false, elapsed: .zero, written: 1, dropped: 0).gap(in: cut)!)
        try draw("缺结尾", gap)
        let saved = try await shown()
        try await saved.saveNow()
        try draw("已保存", saved)
        let failed = try await shown()
        rig.fakes.files.error = .failed(.file, "甲甲")
        try? await failed.saveNow()
        try draw("没存成", failed)
    }
    @Test func 设置行() throws {
        let id = try rig.library.begin(LiveGeometry(width: 120, height: 80, scale: 2, fps: 30), FakeLiveCapture.region, hasAudio: false)
        try Data(count: 3000).write(to: rig.library.movie(id))
        let context = rig.bench.settingsContext(for: rig.id)
        defer { context.close() }
        #expect(try Gallery.draw("RecordVideoTests-没录完的视频", from: parts) { Offscreen.host(CardGroup { UnfinishedRow(context) }, width: 588) } == [])
    }

    /// 上次留下的一段；`isWhole` 为假时是没收尾的分片文件。
    private func leave(isWhole: Bool) async throws {
        let library = try rig.library, id = try library.begin(LiveGeometry(width: 120, height: 80, scale: 2, fps: 30), FakeLiveCapture.region, hasAudio: false)
        let writer = try await ClipWriter(url: library.movie(id), geometry: LiveGeometry(width: 120, height: 80, scale: 2, fps: 30), sources: { [] }, job: Job(), room: { nil }) { _ in }
        for index in 0...50 {
            writer.video(LiveFrame(buffer: FakeLiveSession.pixels(width: 120, height: 80), time: CMTime(value: CMTimeValue(index), timescale: 10)))
            if index % 5 == 0 { await writer.settled() }
        }
        guard !isWhole else { _ = try await writer.finish(at: .seconds(5)); return }
        await writer.settled()
        try await Task.sleep(for: .milliseconds(300))
        let copy = library.movie(id).appendingPathExtension("copy")
        try FileManager.default.copyItem(at: library.movie(id), to: copy)
        await writer.cancel()
        try FileManager.default.moveItem(at: copy, to: library.movie(id))
    }
    private func leaveBroken() throws {
        let library = try rig.library, id = try library.begin(LiveGeometry(width: 120, height: 80, scale: 2, fps: 30), FakeLiveCapture.region, hasAudio: false)
        try Data("坏的".utf8).write(to: library.movie(id))
    }

    @Test func 恢复的询问() async throws {
        var lines: [String] = []
        func recover() async throws {
            try await rig.bench.run(RecordVideo.recover, from: .search)
            lines += ask(try #require(rig.fakes.prompts.asked.last))
        }
        func clear() throws { try FileManager.default.removeItem(at: rig.fakes.folders.make(.recovery, for: rig.id)) ; _ = try rig.fakes.folders.make(.recovery, for: rig.id) }
        try await recover()
        for isWhole in [true, false] { try clear(); try await leave(isWhole: isWhole); try await recover() }
        try clear(); try await leave(isWhole: true); try await leave(isWhole: true); try await recover()
        try leaveBroken(); try await recover()
        try clear(); try await leave(isWhole: true); try leaveBroken(); try leaveBroken(); try await recover()
        try clear(); try leaveBroken(); try await recover()
        try leaveBroken(); try await recover()
        #expect(try Gallery.draw("RecordVideoTests-恢复的询问", from: parts) { list(lines) } == [])
    }
    @Test func 录制中的询问与清单() async throws {
        var lines: [String] = []
        // 停下的原因。
        for reason in [LiveEnding.Reason.targetClosed, .locked, .sleeping, .microphoneLost, .permissionRevoked, .displayRemoved] { lines.append(Ended.live(reason, .seconds(42)).title) }
        for failure in [ClipWriter.Failure.overloaded, .diskFull, .broken] { lines += [Ended.writer(failure, .seconds(42)).title, Ended.writer(failure, .seconds(42)).detail] }
        // 录制中：准备条、控制条上的放弃、未保存清单。
        let task = try await rig.record()
        let plan = try #require(rig.live.plans.last)
        lines += [plan.title, plan.note ?? "", plan.refusal(LiveGeometry(width: 9000, height: 9000, scale: 2, fps: 30)) ?? ""]
        rig.bar.keyStops.compactMap { $0 as? NSButton }.first { $0.accessibilityLabel() == rig.bar.keyStops.compactMap { ($0 as? NSButton)?.accessibilityLabel() }[1] }?.performClick(nil)
        #expect(await eventually { !rig.fakes.prompts.asked.isEmpty })
        lines += ask(rig.fakes.prompts.asked[0])
        for item in rig.component.unsaved { lines += [item.title, item.detail ?? ""] }
        rig.session.end(.locked)
        _ = await task.value
        #expect(await eventually { rig.fakes.prompts.asked.count >= 2 })
        lines += ask(rig.fakes.prompts.asked[1])
        // 结果窗的询问与文件名。
        let result = try await shown()
        for item in rig.component.unsaved { lines += [item.title, item.detail ?? ""] }
        lines.append(result.name)
        for press in [{ result.view?.press(result.view?.names.first ?? "") }, { result.requestClose() }] {
            let count = rig.fakes.prompts.asked.count
            press()
            #expect(await eventually { rig.fakes.prompts.asked.count > count })
            lines += ask(try #require(rig.fakes.prompts.asked.last))
            try await Task.sleep(for: .milliseconds(20))
        }
        let area = FakeLiveCapture.region
        for (code, failure): (FailureCode, ClipWriter.Failure?) in [(.capture, nil), (.capture, .overloaded), (.diskFull, .diskFull), (.capture, .broken), (.file, .broken)] {
            _ = try await rig.component.askAgain(area, .failed(code, "甲甲"), failure)
            lines += ask(try #require(rig.fakes.prompts.asked.last))
        }
        // 清单。
        let manifest = RecordVideo.manifest
        lines += [manifest.title, manifest.summary] + manifest.permissions.values + manifest.storedData + manifest.data.map(\.title) + manifest.scopeTitles.values
        lines += manifest.actions.flatMap { [$0.title, $0.failureTitle ?? ""] + $0.entryTitles.values }
        #expect(try Gallery.draw("RecordVideoTests-清单", from: parts, made: ["mp4"]) { list(lines) } == [])
    }
}

private final class Job: WorkJob {
    var state: WorkState { .running }
    @MainActor func pause() {}
    @MainActor func resume() {}
    func turn() async throws(ActionError) {}
    func take(_ lane: WorkLane, bytes: Int) async throws(ActionError) -> Hold { throw .cancelled }
    func offer(_ lane: WorkLane, bytes: Int) throws(ActionError) -> Hold? { Ledger().hold(label: "帧", for: Ledger().host) }
    func finish() {}
}
