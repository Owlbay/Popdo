import AppKit
@testable import CaptureScroll
import Contracts
import Foundation
import LiveCapture
import Look
import SwiftUI
import Testing
import ToolkitTestSupport

private let scroll = "Packages/Toolkit/Sources/Plugins/Capture/Scroll"
private let parts = [scroll, "Packages/Toolkit/Sources/Plugins/Capture/Common", "Packages/Toolkit/Sources/Shared/Look"]
/// 别的组件交来的按钮，照它们各语言的样子造，好看出顶栏挤不挤。
private let isEnglish = ProcessInfo.processInfo.environment["POPDO_LANGUAGE"] == "en"
private let offers = isEnglish ? ["Edit", "Pin", "Text Recognition"] : ["编辑", "钉住", "识字"]
/// 测试造的字与系统给图标的默认名。
private let made = offers + ["warning", "selected", "pause", "Down", "Fail", "PNG", "磁盘已满", "长截图的临时文件没有写成"]

@MainActor @Suite(.serialized, .enabled(if: Gallery.canDraw, "用 shots.sh 出图时才跑，拉长版还要传还没搬的目录")) struct 各语言出图 {
    private func list(_ lines: [String]) -> Offscreen {
        var seen: Set<String> = []
        let lines = lines.filter { !$0.isEmpty && seen.insert($0).inserted }
        return Offscreen.host(VStack(alignment: .leading, spacing: 4) { ForEach(Array(lines.enumerated()), id: \.offset) { Text(verbatim: $0.element) } }.padding(16).frame(width: 640, alignment: .leading))
    }
    private func draw(_ name: String, _ make: () throws -> Offscreen) throws {
        #expect(try Gallery.draw("ScrollOffscreenTests-\(name)", from: parts, made: made, make) == [])
    }

    private func strip(_ hint: ScrollHint, canUndo: Bool = true) -> Offscreen {
        let content = hint.strip(canUndo: canUndo) { _ in }!
        return Offscreen.host(StatusStrip(content, width: hint.width(of: content)))
    }
    @Test func 提示条() throws {
        let hints: [(String, ScrollHint)] = [("开始", .begin), ("往回", .backward), ("正忙", .busy), ("重复", .repeated), ("一直动", .moving), ("上限", .limit),
                                            ("分辨率", .reframed), ("拼接中", .finishing)]
        for (name, hint) in hints { try draw("提示-\(name)") { strip(hint) } }
        try draw("提示-重复-首段") { strip(.repeated, canUndo: false) }
        for (name, why) in [("盘满", isEnglish ? "The disk is full" : "磁盘已满"), ("没写成", isEnglish ? "Couldn’t write the file" : "长截图的临时文件没有写成")] {
            try draw("提示-\(name)") { strip(.stuck(why)) }
        }
        try draw("跟丢") { Offscreen.host(LostBadge()) }
        try draw("预览") {
            let side = SidePreview { _ in }
            side.show((360, 5000), viewport: 600, seams: [], canUndo: true, isPaused: false)
            return Offscreen.host(side, width: 180)
        }
    }

    private func shown(_ rig: Rig, to row: Int = 400) async throws -> LongResult {
        rig.handoff.offers = zip(["capture.editor.open", "capture.pin.pin", "ocr.text"], offers).map {
            ActionDescriptor(id: ActionID($0), title: $1, symbol: ["pencil", "pin", "text.viewfinder"][offers.firstIndex(of: $1)!], accepts: [.image], entries: [.resultPanel])
        }
        let result = try await rig.finished(to: row)
        #expect(await soon { result.view?.overview.thumbnail != nil })
        return result
    }
    private func window(_ name: String, _ result: LongResult) async throws {
        for (suffix, size) in [("", CGSize(width: 900, height: 560)), ("-最窄", CGSize(width: 640, height: 420))] {
            let view = try #require(result.view)
            _ = Offscreen.host(view, width: size.width, height: size.height)
            #expect(await soon { view.page.isLoaded })
            try draw("完成窗\(name)\(suffix)") { Offscreen.host(view, width: size.width, height: size.height) }
        }
    }
    @Test func 完成窗() async throws {
        let rig = try Rig(), result = try await shown(rig)
        try await window("", result)
        result.copyImage()
        #expect(await soon { result.isCopied })
        try await window("-已复制", result)
        rig.bench.clipboard.error = .failed(.clipboard, "Fail")
        result.copyImage()
        #expect(await soon { result.view!.texts.contains { $0.contains("Fail") } })
        try await window("-没复制", result)
        rig.fakes.files.error = .failed(.diskFull, "")
        rig.fakes.prompts.answer = { _ in nil }
        try? await result.saveNow()
        rig.fakes.files.error = nil
        try await result.saveNow()
        try await window("-已保存", result)
        await rig.close()
    }
    @Test func 分段() async throws {
        let rig = try Rig(Page(content: Page.numbered(750))), result = try await shown(rig, to: 16_800)
        try await window("-分段", result)
        await rig.close()
    }

    /// 画不进图里的：询问、未保存清单、清单里的字与旁白。
    @Test func 清单() async throws {
        var lines: [String] = []
        func ask(_ question: Question) -> [String] { [question.title, question.detail ?? "", question.buttons.map(\.title).joined(separator: " ／ ")] }
        let rig = try Rig()
        for reason in [LiveEnding.Reason.locked, .sleeping, .displayRemoved, .targetClosed, .permissionRevoked, .failed("x")] {
            let ended = try #require(Ended(reason, failure: nil, height: 17_400))
            lines += [ended.title, ended.detail]
        }
        lines.append(try #require(Ended(.stopped, failure: "Fail", height: 17_400)).title)
        // 一张都没截到时的询问。
        for error in [ActionError.failed(.capture, "录制出错"), Missed.badFormat.error, .stale] {
            rig.live.nextStartError = error
            let count = rig.fakes.prompts.asked.count, task = try await rig.prepare()
            rig.live.begin()
            #expect(await soon { rig.fakes.prompts.asked.count > count })
            lines += ask(rig.fakes.prompts.asked[count])
            _ = await task.value
        }
        // 拼接中：未保存清单、放弃的询问、控件的旁白名。
        let task = try await rig.begin()
        await rig.grow(to: 300); await rig.grow(to: 500)
        for item in rig.component!.unsaved { lines += [item.title, item.detail ?? ""] }
        let side = rig.side
        lines += [side.accessibilityLabel() ?? ""] + side.names
        let count = rig.fakes.prompts.asked.count
        side.buttons[1].performClick(nil)
        #expect(await soon { rig.fakes.prompts.asked.count > count })
        lines += ask(rig.fakes.prompts.asked[count])
        side.buttons[2].performClick(nil)
        _ = await task.value
        let result = try #require(rig.results.first)
        for item in rig.component!.unsaved { lines += [item.title, item.detail ?? ""] }
        lines.append(result.name.replacingOccurrences(of: #"\d\d-\d\d \d\d\.\d\d"#, with: "01-01 09.00", options: .regularExpression))
        let view = try #require(result.view)
        lines += [view.page.accessibilityLabel() ?? ""]
        // 关窗、存不进去。
        for run in [{ result.requestClose() }, { rig.fakes.files.error = .failed(.diskFull, "甲"); result.save() }, { rig.fakes.files.error = .failed(.file, "甲"); result.save() }] {
            let count = rig.fakes.prompts.asked.count
            run()
            #expect(await soon { rig.fakes.prompts.asked.count > count })
            // 临时文件夹的名字每次不同，换成固定的，两套图才比得了。
            lines += ask(try #require(rig.fakes.prompts.asked.last)).map { $0.replacingOccurrences(of: rig.fakes.files.folder.lastPathComponent, with: "Folder") }
            try await Task.sleep(for: .milliseconds(30))
        }
        let manifest = ScrollComponent.manifest
        lines += [manifest.title, manifest.summary, LostBadge.text] + manifest.permissions.values + manifest.storedData + manifest.data.map(\.title) + manifest.scopeTitles.values
        lines += manifest.actions.flatMap { [$0.title, $0.failureTitle ?? ""] + $0.entryTitles.values }
        try draw("清单") { list(lines) }
        await rig.close()
    }
}
