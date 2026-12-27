import AppKit
import Contracts
import Foundation
import LiveCapture
@testable import RecordCommon
@testable import RecordVideo
import Testing
import ToolkitTestSupport
import Words

/// 默认文件名跟界面语言；英文的按钮更宽，窗口缩到最窄时尺寸与大小仍要看得全。
@MainActor @Suite struct 录屏的取字 {
    private static func matches(_ prefix: String) async throws -> Bool {
        let result = try await Rig().finished()
        return result.name.wholeMatch(of: try Regex("\(prefix) \\d\\d-\\d\\d \\d\\d\\.\\d\\d\\.mp4")) != nil
    }

    @Test(.enabled(if: Words.language == .zhHans && !Words.isLong)) func 中文界面的文件名() async throws { #expect(try await Self.matches("录屏")) }
    /// 占位填什么，译的人从键上看不出来。
    @Test(arguments: ["Common", "Video"]) func 带占位的键都有注释(_ module: String) throws {
        let table = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../Sources/Plugins/Record/\(module)/Localizable.xcstrings").standardizedFileURL
        let json = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: table)) as? [String: Any])
        let strings = try #require(json["strings"] as? [String: [String: Any]])
        #expect(strings.filter { $0.key.contains("%") && $0.value["comment"] == nil }.keys.sorted() == [])
    }
    @Test func 英文的询问与旁白() async {
        await #expect(processExitsWith: .success) {
            setenv("POPDO_LANGUAGE", "en", 1)
            try await Task { @MainActor in
                // 原因本身就是「录制出错」时不说两遍。
                for ended in [Ended.writer(.broken, .seconds(1)), .live(.failed("说明"), .seconds(1))] { #expect(ended.title == "Recording Failed") }
                #expect(Ended.writer(.diskFull, .seconds(1)).title == "Recording Stopped: The disk is full")
                #expect(RecordVideo.manifest.permissions[.screenCapture] == "Reads the screen only while you’re recording")
                let parts = try #require(TrimBar(duration: .seconds(5)).accessibilityChildren() as? [NSAccessibilityElement])
                #expect(parts.map { $0.accessibilityLabel() } == ["Trim Start", "Trim End", "Playback position"])

                // 失败提示的标题要说没做成，动作名照旧。
                let start = try #require(RecordVideo.manifest.actions.first { $0.id == RecordVideo.start })
                #expect(start.title == "Record Screen" && start.failureTitle == "Couldn’t Record Screen")

                let rig = try Rig(), library = try rig.library
                for _ in 0...1 {
                    let id = try library.begin(LiveGeometry(width: 120, height: 80, scale: 2, fps: 30), FakeLiveCapture.region, hasAudio: false)
                    try Data("坏的".utf8).write(to: library.movie(id))
                }
                try await rig.bench.run(RecordVideo.recover, from: .search)
                let asked = try #require(rig.fakes.prompts.asked.last)
                #expect(asked.title == "Couldn’t Recover Unfinished Recordings" && asked.detail == "2 files are incomplete.")

                let task = try await rig.prepare()
                _ = try await rig.component.askAgain(FakeLiveCapture.region, .failed(.capture, "甲甲"), .overloaded)
                #expect(rig.fakes.prompts.asked.last?.detail == "Your Mac couldn’t keep up.")
                rig.live.cancel()
                _ = await task.value

                // 存不到时一件事不说两遍；别的原因照旧接在标题后面。
                let result = try await rig.finished()
                for (error, text) in [(ActionError.failed(.file, "Can’t save here. Choose another folder."), "Can’t save here. Choose another folder."), (.failed(.diskFull, "The disk is full"), "Couldn’t Save: The disk is full")] {
                    rig.fakes.files.error = error
                    try? await result.saveNow()
                    #expect(result.view?.toast?.text == text)
                }
            }.value
        }
    }
    /// 界面语言一个进程只定一次，另起一个英文的。窗口建了不显示，红绿灯占的位置照算。
    @Test func 英文界面的文件名与最窄的结果窗() async {
        await #expect(processExitsWith: .success) {
            setenv("POPDO_LANGUAGE", "en", 1)
            try await Task { @MainActor in
                #expect(try await Self.matches("Screen Recording"))
                let rig = try Rig()
                rig.handoff.offers[.resultPanel] = [ActionDescriptor(id: "record.gif.convert", title: "Convert to GIF", symbol: "photo.stack", accepts: [.video, .file])]
                let result = try await rig.finished(), view = try #require(result.view)
                let window = ResultWindow(view, title: "Video", commands: result)
                view.detailText = "3840 × 2160, 888.8 MB"
                rig.fakes.files.error = .failed(.diskFull, "The disk is full")
                try? await result.saveNow()   // 「Try Again」是最宽的一种
                window.setContentSize(window.contentMinSize)
                view.layoutSubtreeIfNeeded()
                func labels(_ view: NSView) -> [NSTextField] { ((view as? NSTextField).map { [$0] } ?? []) + view.subviews.flatMap(labels) }
                let detail = try #require(labels(view).first { $0.stringValue == view.detailText })
                #expect(view.frame.width == 640 && result.names.contains("Try Again") && result.names.contains("Convert to GIF"))
                #expect(detail.frame.width >= detail.fittingSize.width, "明细放不下：\(detail.frame.width) < \(detail.fittingSize.width)")
                window.close()
            }.value
        }
    }
}
