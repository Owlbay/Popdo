import AppKit
import Contracts
import Look
@testable import RecordGIF
import Testing
import ToolkitTestSupport
import Words

/// 默认文件名跟界面语言；英文的选项更长，右侧栏与底部仍要放得下。
@MainActor @Suite struct 动图的取字 {
    private static func matches(_ prefix: String) async throws -> Bool {
        let result = try await Rig().finished()
        return result.name.wholeMatch(of: try Regex("\(prefix) \\d\\d-\\d\\d \\d\\d\\.\\d\\d\\.gif")) != nil
    }

    @Test(.enabled(if: Words.language == .zhHans && !Words.isLong)) func 中文界面的文件名() async throws { #expect(try await Self.matches("动图")) }
    /// 有的地区百分号前有空格，进度数字那一格要跟着宽；中文与美国仍是画板的 38。
    @Test(arguments: ["zh-Hans_CN", "en_US", "en_DE", "en_FR", "en_SE"]) func 导出进度的百分比放得下(_ identifier: String) throws {
        let progress = GIFProgress(locale: Locale(identifier: identifier))
        progress.part = 1
        progress.frame = CGRect(origin: .zero, size: progress.intrinsicContentSize)
        progress.layoutSubtreeIfNeeded()
        let percent = try #require(progress.subviews.first as? NSTextField)
        #expect(percent.frame.width >= percent.fittingSize.width)
        if ["zh-Hans_CN", "en_US"].contains(identifier) { #expect(progress.intrinsicContentSize.width == 192) }
    }
    /// 右侧有参数栏，窗口最窄时画面只剩 424 点。原因用应用给的最长一句的英文。
    @Test func 窗口最窄时提示不出画面() async throws {
        let result = try await Rig().finished(), view = try #require(result.view)
        view.toast = .init(.failure, "Couldn’t Save: Can’t save here. Choose another folder.", buttons: [.init("Save Elsewhere…", isPrimary: false) {}])
        func strip() throws -> StatusStrip { try #require(view.subviews.lazy.flatMap(\.subviews).compactMap { $0 as? StatusStrip }.first) }
        for (width, height) in [(900, 40), (640, 56), (900, 40)] as [(CGFloat, CGFloat)] {
            _ = Offscreen.host(view, width: width, height: width == 640 ? 420 : 530)
            let strip = try strip(), canvas = try #require(strip.superview)
            #expect(strip.frame.minX >= 12 && strip.frame.maxX <= canvas.bounds.width - 12 && strip.frame.height == height)
        }
    }
    /// 占位填什么，译的人从键上看不出来。
    @Test func 带占位的键都有注释() throws {
        let table = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../Sources/Plugins/Record/GIF/Localizable.xcstrings").standardizedFileURL
        let json = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: table)) as? [String: Any])
        let strings = try #require(json["strings"] as? [String: [String: Any]])
        #expect(strings.filter { $0.key.contains("%") && $0.value["comment"] == nil }.keys.sorted() == [])
    }
    /// 界面语言一个进程只定一次，另起一个英文的。
    @Test func 英文界面的文件名与词句() async {
        await #expect(processExitsWith: .success) {
            setenv("POPDO_LANGUAGE", "en", 1)
            try await Task { @MainActor in
                #expect(try await Self.matches("GIF"))
                for ended in [Ended.writer(.broken, .seconds(1)), .live(.failed("说明"), .seconds(1))] { #expect(ended.title == "Recording Failed") }
                #expect(Ended.writer(.overloaded, .seconds(5)).detail == "The first 00:05 was kept. Select a smaller area to avoid this.")
                #expect(RecordGIF.manifest.permissions[.screenCapture] == "Reads the screen only while you’re recording")
                let start = try #require(RecordGIF.manifest.actions.first { $0.id == RecordGIF.start })
                // 提示窗的标题每个实词大写；进度条旁白说的是正在做什么。
                let progress = GIFProgress(locale: Locale(identifier: "en_US")); progress.part = 0.5
                #expect(progress.accessibilityLabel() == "Exporting…")
                #expect(start.title == "Record GIF" && start.failureTitle == "Couldn’t Record GIF")
                let rig = try Rig(), result = try await rig.finished()
                #expect(await soon { result.panel?.size.hasPrefix("About ") == true })
                #expect(result.names == ["Discard", "Save…", "Dimensions", "Frame Rate", "Loop", "Once", "Play"])
                // 右侧栏没有被撑宽：英文放得进画板定的宽度。
                #expect(result.panel?.fittingSize.width == 216)
                // 存不到时一件事不说两遍；别的原因照旧接在标题后面。
                for (error, text) in [(ActionError.failed(.file, "Can’t save here. Choose another folder."), "Can’t save here. Choose another folder."), (.failed(.diskFull, "The disk is full"), "Couldn’t Save: The disk is full")] {
                    rig.fakes.files.error = error
                    try? await result.saveNow()
                    #expect(result.view?.toast?.text == text)
                }
            }.value
        }
    }
}
