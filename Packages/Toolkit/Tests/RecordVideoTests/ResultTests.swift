import AppKit
import AVFoundation
import Contracts
import Foundation
import LiveCapture
@testable import RecordCommon
@testable import RecordVideo
import Testing
import ToolkitTestSupport

@MainActor @Suite struct 录制结果 {
    private let rig: Rig
    init() throws { rig = try Rig() }

    @Test func 窗里写什么_默认文件名() async throws {
        let result = try await rig.finished(), view = try #require(result.view)
        #expect(view.texts.contains("视频") && view.texts.contains { $0.hasPrefix("120 × 80，") })
        #expect(result.names == ["放弃", "保存…", "播放"])   // 动图没开就没有「转成动图」；没有声音就没有音量
        #expect(result.name.wholeMatch(of: /录屏 \d\d-\d\d \d\d\.\d\d\.mp4/) != nil)
    }
    @Test func 存好了窗口留着_关窗才删暂存() async throws {
        let result = try await rig.finished(), window = result.headless!
        #expect(rig.component.unsaved[0].id.isCurrent)
        try await result.saveNow()
        let saved = try #require(result.savedURL)
        #expect(result.view?.texts.contains("已保存") == true && result.names == ["保存…", "在访达中显示", "播放"] && rig.component.unsaved.isEmpty && !window.isClosed)
        #expect(rig.bench.ledger.entries().isEmpty && rig.clips.count == 1)
        let folder = try #require(rig.fakes.folders.existing(.recovery, of: rig.id))
        #expect(ClipLibrary.usage(of: folder).count == 0)   // 这时意外退出，下次也不会当成没录完的
        #expect(try await AVURLAsset(url: saved).load(.duration).seconds < 1.01)
        result.view?.press("在访达中显示")
        #expect(rig.fakes.files.revealed == [[saved]])
        result.requestClose()
        #expect(await eventually { rig.clips.isEmpty } && window.isClosed && rig.asked.isEmpty && rig.results.isEmpty)
        #expect(FileManager.default.fileExists(atPath: saved.path))
    }
    @Test func 不保存就关要先问_三个答案() async throws {
        let result = try await rig.finished(), window = result.headless!
        result.requestClose()
        #expect(await eventually { rig.asked == ["保存这段录制？"] })
        #expect(rig.fakes.prompts.asked[0].detail == "不保存就会丢失。" && rig.fakes.prompts.asked[0].buttons.map(\.title) == ["不保存", "取消", "保存…"])
        try await Task.sleep(for: .milliseconds(20))
        #expect(!window.isClosed && rig.clips.count == 1)   // 取消
        rig.press("save", on: "保存这段录制？")
        rig.fakes.files.onSave = { _ in nil }
        result.requestClose()
        #expect(await eventually { rig.fakes.files.names.count == 1 })
        try await Task.sleep(for: .milliseconds(20))
        #expect(!window.isClosed && rig.clips.count == 1)   // 保存面板里又取消了
        let place = rig.fakes.files.folder
        rig.fakes.files.onSave = { place.appending(path: $0) }
        result.requestClose()
        #expect(await eventually { window.isClosed && rig.clips.isEmpty } && rig.fakes.files.saved.count == 1)

        let other = try await rig.finished()
        rig.press("discard", on: "保存这段录制？")
        other.requestClose()
        #expect(await eventually { rig.clips.isEmpty && rig.results.isEmpty } && rig.fakes.files.saved.count == 1)
    }
    @Test func 垃圾桶先问再删() async throws {
        let result = try await rig.finished()
        result.view?.press("放弃")
        #expect(await eventually { rig.asked == ["放弃这段录制？"] })
        try await Task.sleep(for: .milliseconds(20))
        #expect(rig.clips.count == 1)
        rig.press("discard", on: "放弃这段录制？")
        result.view?.press("放弃")
        #expect(await eventually { rig.clips.isEmpty && rig.results.isEmpty })
    }
    /// 完成标准 2。
    @Test func 没存成_片段还在_不破坏同名的旧文件_可以重试() async throws {
        let result = try await rig.finished(), old = rig.fakes.files.folder.appending(path: result.name)
        try FileManager.default.createDirectory(at: rig.fakes.files.folder, withIntermediateDirectories: true)
        try Data("旧文件".utf8).write(to: old)
        rig.fakes.files.error = .failed(.diskFull, "磁盘已满")
        await #expect(throws: ActionError.failed(.diskFull, "磁盘已满")) { try await result.saveNow() }
        #expect(result.view?.texts.contains("没有保存：磁盘已满") == true && result.names == ["放弃", "重试", "换个位置…", "播放"])
        #expect(try Data(contentsOf: old) == Data("旧文件".utf8) && rig.component.unsaved.count == 1)
        #expect(try FileManager.default.contentsOfDirectory(atPath: rig.fakes.files.folder.path) == [result.name])
        rig.fakes.files.error = nil
        result.view?.press("重试")
        #expect(await eventually { result.names.contains("保存…") } && rig.component.unsaved.isEmpty)
        #expect(result.view?.texts.contains("已保存") == true)
    }
    @Test func 写不进那个文件夹_照旧说没有保存和原因() async throws {
        let result = try await rig.finished()
        rig.fakes.files.error = .failed(.file, "存不到这里，换个文件夹")
        try? await result.saveNow()
        #expect(result.view?.texts.contains("没有保存：存不到这里，换个文件夹") == true && result.names.contains("换个位置…"))
    }
    @Test func 存的时候再按一次还是同一次_不能关() async throws {
        let result = try await rig.finished(), gate = Gate()
        rig.fakes.files.panel = gate
        result.save(); result.save()
        #expect(await eventually { gate.arrivals == 1 })
        #expect(result.view?.buttons.first { $0.title == "保存…" }?.isEnabled == false)
        result.requestClose()
        #expect(result.headless?.isClosed == false && rig.asked.isEmpty)
        gate.open()
        #expect(await eventually { result.savedURL != nil } && rig.fakes.files.names.count == 1)
    }
    @Test func 转成动图_对方做完之前文件不删() async throws {
        rig.handoff.offers[.resultPanel] = [ActionDescriptor(id: "record.gif.convert", title: "转成动图", symbol: "photo.stack", accepts: [.video, .file])]
        let result = try await rig.finished(), gate = Gate(), window = result.headless!
        #expect(result.names == ["放弃", "转成动图", "保存…", "播放"])
        rig.handoff.answer = { await gate.wait(); return nil }
        result.view?.press("转成动图")
        #expect(await eventually { gate.arrivals == 1 })
        guard case .video(let file)? = rig.handoff.calls.first?.input else { Issue.record("没有交出视频"); return }
        #expect(file == FileRef(result.clip.url, grant: .ownExport))
        rig.press("discard", on: "保存这段录制？")
        result.requestClose()
        #expect(await eventually { window.isClosed })
        try await Task.sleep(for: .milliseconds(50))
        #expect(FileManager.default.fileExists(atPath: file.url.path) && rig.component.unsaved.isEmpty)
        gate.open()
        #expect(await eventually { rig.clips.isEmpty && rig.results.isEmpty })
        // 动图关掉以后按钮跟着没有。
        let other = try await rig.finished()
        rig.handoff.offers = [:]
        rig.handoff.changes.send()
        #expect(other.names == ["放弃", "保存…", "播放"])
    }

    // MARK: 停用与退出（VID-05）

    @Test func 录制中停用_保存_停下并存走() async throws {
        let task = try await rig.record(2)
        rig.bench.answer(.save)
        try await rig.bench.runtime.disable([rig.id])
        #expect(await task.value.isSuccess)
        #expect(rig.fakes.files.saved.count == 1 && rig.clips.isEmpty && rig.bench.ledger.entries().isEmpty && rig.bench.runtime.liveInstance(of: rig.id) == nil)
    }
    @Test func 录制中停用_取消_照常录着() async throws {
        let task = try await rig.record()
        rig.bench.answer(nil)
        await #expect(throws: ActionError.cancelled) { try await rig.bench.runtime.disable([rig.id]) }
        #expect(rig.session.state == .running && rig.bench.runtime.admission(of: rig.id) == nil)
        await rig.session.stop()
        #expect(await task.value.isSuccess)
    }
    @Test func 录制中停用_保存面板里取消_已停下但不丢() async throws {
        let task = try await rig.record()
        rig.bench.answer(.save)
        rig.fakes.files.onSave = { _ in nil }
        await #expect(throws: ActionError.cancelled) { try await rig.bench.runtime.disable([rig.id]) }
        #expect(await task.value.isSuccess)
        #expect(rig.results.first?.isUnsaved == true && rig.results.first?.headless?.isClosed == false && rig.bench.runtime.admission(of: rig.id) == nil)
    }
    @Test func 录制中停用_不保存_片段留着待恢复() async throws {
        let task = try await rig.record(2)
        try await rig.bench.runtime.disable([rig.id])
        #expect(await task.value.error != nil)
        #expect(rig.clips.count == 1 && rig.bench.ledger.entries().isEmpty && rig.live.occupancy == nil)
        #expect(await (try rig.library).scan().clips.first?.lasts(2) == true)
    }
    @Test func 结果窗开着停用_不保存就关窗删掉() async throws {
        let result = try await rig.finished(), window = result.headless!
        try await rig.bench.runtime.disable([rig.id])
        #expect(window.isClosed && rig.clips.isEmpty && rig.bench.ledger.entries().isEmpty)
    }
    @Test func 停用时开着的询问收起_不当成用户的回答() async throws {
        let gate = Gate(), task = try await rig.record()
        rig.fakes.prompts.window = gate
        rig.session.end(.locked)
        _ = await task.value
        #expect(await eventually { gate.arrivals == 1 })
        let result = rig.results[0]
        var hasFlashed = false
        let watching = Task { while !Task.isCancelled { if result.headless != nil { hasFlashed = true }; await Task.yield() } }
        try await rig.bench.runtime.disable([rig.id])
        gate.open()
        try await Task.sleep(for: .milliseconds(20))
        watching.cancel()
        #expect(!hasFlashed && result.headless == nil && rig.bench.ledger.entries().isEmpty)
    }
}
