import AppKit
import Contracts
import Foundation
import LiveCapture
import Look
@testable import RecordCommon
@testable import RecordGIF
import SwiftUI
import Testing
import ToolkitTestSupport

private let gif = "Packages/Toolkit/Sources/Plugins/Record/GIF"
private let parts = [gif, "Packages/Toolkit/Sources/Plugins/Record/Common", "Packages/Toolkit/Sources/Services/LiveCapture", "Packages/Toolkit/Sources/Shared/Look"]

/// 动图窗的各种样子，以及画不进图里的询问、准备条上的字与清单。
@MainActor @Suite(.serialized, .enabled(if: Gallery.canDraw, "用 shots.sh 出图时才跑，拉长版还要传还没搬的目录")) struct 各语言出图 {
    private let rig: Rig
    init() throws { rig = try Rig() }

    /// 文件名、测试造的原因，以及系统给符号图片的默认名（图本身标了不念）。
    private let made = ["演示.mp4", "甲甲", "MB", "KB", "mp4", "warning", "Timer", "selected", "GIF"]

    private func list(_ lines: [String]) -> Offscreen {
        var seen: Set<String> = []
        let lines = lines.filter { !$0.isEmpty && seen.insert($0).inserted }
        return Offscreen.host(VStack(alignment: .leading, spacing: 4) { ForEach(Array(lines.enumerated()), id: \.offset) { Text(verbatim: $0.element) } }.padding(16).frame(width: 640, alignment: .leading))
    }
    private func ask(_ question: Question) -> [String] { [question.title, question.detail ?? "", question.buttons.map(\.title).joined(separator: " ／ ")] }
    /// 画面取好、大小估完再画，两次画出来才比得了。
    private func settle(_ result: GIFResult) async {
        #expect(await soon { !(result.foot?.trim.frames.isEmpty ?? true) && result.panel?.size.isEmpty == false })
    }
    private func draw(_ name: String, _ result: GIFResult) throws {
        for (suffix, size) in [("", CGSize(width: 900, height: 530)), ("-最窄", CGSize(width: 640, height: 420))] {
            #expect(try Gallery.draw("RecordGIFTests-动图窗\(name)\(suffix)", from: parts, made: made) { Offscreen.host(try #require(result.view), width: size.width, height: size.height) } == [])
        }
    }
    private func converted(seconds: Double) async throws -> GIFResult {
        _ = try await rig.drop(try await rig.movie("演示.mp4", (1280, 800), seconds: seconds))
        return try #require(rig.results.last)
    }

    @Test func 动图窗() async throws {
        let recorded = try await rig.finished()
        await settle(recorded)
        try draw("", recorded)
        recorded.view?.toast = .init(.warning, ClipWriter.Summary(isWhole: false, elapsed: .zero, written: 1, dropped: 0)
            .gap(in: Clip(id: UUID(), url: rig.desk, startedAt: Date(), width: 1, height: 1, elapsed: .zero, bytes: 0, hasAudio: false, isWhole: false))!)
        try draw("-缺结尾", recorded)
        recorded.view?.toast = nil
        recorded.show(isFull: true)
        try draw("-录满", recorded)
        try await recorded.saveNow()
        try draw("-已保存", recorded)
        rig.fakes.files.error = .failed(.file, "甲甲")
        try? await recorded.saveNow()
        try draw("-没存成", recorded)
    }
    @Test func 长视频与导出中() async throws {
        let long = try await converted(seconds: 40)
        await settle(long)
        try draw("-长视频", long)
        // 导出的名额被占着：排队。
        let work = try #require(rig.bench.capabilities.service(.workload, for: rig.bench.ledger.host)), job = try work.begin("占着", .foreground)
        let slot = try #require(try job.offer(.gifExport, bytes: 1))
        let saving = Task { try await long.saveNow() }
        #expect(await soon { long.export == .waiting })
        try draw("-排队", long)
        // 指明要顶栏那几样：测试里另有一个只列按钮的同名写法。
        let top: [NSView] = long.view?.buttons ?? []
        let progress = try #require(top.first as? GIFProgress)
        progress.part = 0.4
        long.view?.needsLayout = true
        try draw("-导出中", long)
        saving.cancel()
        _ = try? await saving.value
        slot.release(); job.finish()
    }

    @Test func 询问与清单() async throws {
        var lines: [String] = []
        // 自己停下的原因。
        for reason in [LiveEnding.Reason.targetClosed, .locked, .sleeping, .permissionRevoked, .displayRemoved] { lines.append(Ended.live(reason, .seconds(12)).title) }
        for failure in [ClipWriter.Failure.overloaded, .diskFull, .broken] { lines += [Ended.writer(failure, .seconds(12)).title, Ended.writer(failure, .seconds(12)).detail] }
        // 准备条、录制中。从选区工具栏进来的多一句说明。
        let marked = try await rig.prepare(from: .selectionToolbar)
        lines.append(rig.live.plans.last?.note ?? "")
        rig.live.cancel()
        _ = await marked.value
        rig.handoff.offers[.livePrep] = [ActionDescriptor(id: "record.video.start", title: "甲甲", symbol: "video", usesTarget: true)]
        let task = try await rig.record()
        let plan = try #require(rig.live.plans.last)
        lines += [plan.title, plan.note ?? "", plan.refusal(LiveGeometry(width: 9000, height: 9000, scale: 2, fps: 30)) ?? ""]
        for item in plan.items {
            switch item {
            case .segment(let label, let options, _): lines += [label] + options.map(\.title)
            case .button(_, let title, _): lines.append(title)
            default: break
            }
        }
        for item in rig.component.unsaved { lines += [item.title, item.detail ?? ""] }
        // 控制条上第二个是放弃；问完照常录着。
        rig.bar.press(rig.bar.names[1])
        #expect(await eventually { !rig.fakes.prompts.asked.isEmpty })
        lines += ask(try #require(rig.fakes.prompts.asked.last))
        rig.session.changeFraming()
        #expect(await eventually { rig.bar.names.count == 2 })
        lines += Offscreen.host(rig.bar).words
        await rig.session.stop()
        _ = await task.value
        // 动图窗的询问与未保存。
        let result = try #require(rig.results.last)
        for item in rig.component.unsaved { lines += [item.title, item.detail ?? ""] }
        for press in [{ result.view?.press(result.names.first ?? "") }, { result.requestClose() }, { result.tell(.writer(.diskFull, .seconds(12))) }, { result.tell(.live(.locked, .seconds(12))) }] {
            let count = rig.fakes.prompts.asked.count
            press()
            #expect(await eventually { rig.fakes.prompts.asked.count > count })
            lines += ask(try #require(rig.fakes.prompts.asked.last))
            try await Task.sleep(for: .milliseconds(20))
        }
        // 打不开的视频。
        let bad = rig.desk.appending(path: "甲甲.mov")
        try FileManager.default.createDirectory(at: rig.desk, withIntermediateDirectories: true)
        try Data("坏的".utf8).write(to: bad)
        _ = try await rig.drop(bad)
        lines += ask(try #require(rig.fakes.prompts.asked.last))
        if case .failed(_, let text) = try await rig.hand(bad).error { lines.append(text) }
        for code in [ENOSPC, EIO] { if case .failed(_, let text) = GIFExport.explain(NSError(domain: NSPOSIXErrorDomain, code: Int(code))) { lines.append(text) } }
        // 没录到时的几种说法。
        for (code, failure): (FailureCode, ClipWriter.Failure?) in [(.capture, nil), (.capture, .overloaded), (.diskFull, .diskFull), (.capture, .broken), (.file, .broken)] {
            _ = try await rig.component.askAgain(FakeLiveCapture.region, .failed(code, "录制出错"), failure)
            lines += ask(try #require(rig.fakes.prompts.asked.last))
        }
        // 清单。
        let manifest = RecordGIF.manifest
        lines += [manifest.title, manifest.summary] + manifest.permissions.values + manifest.storedData + manifest.data.map(\.title) + manifest.scopeTitles.values
        lines += manifest.actions.flatMap { [$0.title, $0.failureTitle ?? ""] + $0.entryTitles.values }
        #expect(try Gallery.draw("RecordGIFTests-清单", from: parts, made: made) { list(lines) } == [])
    }
}
