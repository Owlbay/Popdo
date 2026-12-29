import AppKit
@testable import CaptureCommon
@testable import CaptureScroll
import Contracts
import Foundation
import Look
import Testing
import ToolkitTestSupport
import Words

/// 英文比中文长：提示条与最窄的完成窗里都要放得下。
@MainActor @Suite struct 长截图的取字 {
    private static func labels(_ view: NSView) -> [NSTextField] { ((view as? NSTextField).map { [$0] } ?? []) + view.subviews.flatMap(labels) }
    /// 这个框里写不写得下，且至多两行。
    private static func isCut(_ label: NSTextField) -> Bool {
        let needed = label.attributedStringValue.boundingRect(with: CGSize(width: label.frame.width - 4, height: 10_000), options: .usesLineFragmentOrigin).height
        let line = label.font!.ascender - label.font!.descender
        return needed > label.frame.height + 0.5 || needed > line * 2.5
    }
    /// 每种提示的毛病，没有就是空的；并给出比 318 宽了的那几种。
    private static func hints(_ reasons: [String]) -> (faults: [String], widened: Set<String>) {
        var faults: [String] = [], widened: Set<String> = []
        let hints: [(String, ScrollHint, Bool)] = [("begin", .begin, false), ("backward", .backward, false), ("busy", .busy, false), ("repeated", .repeated, true), ("repeated", .repeated, false),
                                                   ("moving", .moving, false), ("limit", .limit, false), ("reframed", .reframed, false), ("finishing", .finishing, false)]
            + reasons.map { ("stuck", .stuck($0), false) }
        for (name, hint, canUndo) in hints {
            let content = hint.strip(canUndo: canUndo) { _ in }!, width = hint.width(of: content), strip = StatusStrip(content, width: width)
            _ = Offscreen.host(strip)
            let text = labels(strip).first { $0.stringValue == content.text }!, buttons = strip.keyStops
            if strip.frame.width != width || isCut(text) { faults.append("\(name) 截断：\(content.text) \(text.frame)") }
            if !buttons.allSatisfy({ strip.bounds.contains($0.frame) && $0.frame.minX >= text.frame.maxX - 2 }) { faults.append("\(name) 按钮：\(buttons.map(\.frame))") }
            if width > ScrollHint.width {
                widened.insert(name)
                // 加宽以后靠着屏幕右缘的选区：仍在屏幕里，也仍在选区下方。
                let screen = CGRect(x: 0, y: 0, width: 1440, height: 900), selection = CGRect(x: 1200, y: 300, width: 240, height: 400)
                let at = FloatingPanel.below(selection, size: strip.frame.size, in: screen)
                if !screen.contains(at) || at.intersects(selection) { faults.append("\(name) 位置：\(at)") }
            }
        }
        return (faults, widened)
    }
    /// 分块暂存与接底栏时停住能给出的原因，英文从翻译表里取，改了译文这里跟着量。
    private static func stuckReasons() -> [String] {
        let table = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../Sources/Plugins/Capture/Scroll/Localizable.xcstrings").standardized
        let strings = (try? JSONSerialization.jsonObject(with: Data(contentsOf: table)) as? [String: Any])?["strings"] as? [String: Any] ?? [:]
        return ["磁盘已满", "临时文件没有写成", "长截图的临时文件没有写成", "scroll.chunk.png", "内存不足", "长截图的临时文件读不出来", "画面格式不对", "读不到画面"].map { key in
            let english = ((strings[key] as? [String: Any])?["localizations"] as? [String: Any])?["en"] as? [String: Any]
            return (english?["stringUnit"] as? [String: Any])?["value"] as? String ?? "缺：\(key)"
        }
    }
    @Test(.enabled(if: Words.language == .zhHans && !Words.isLong)) func 中文提示条一律318宽() {
        let found = Self.hints(["磁盘已满"])
        #expect(found.faults == [] && found.widened == [])
    }
    @Test func 英文每种提示都不截断_只有两种加宽() async {
        await #expect(processExitsWith: .success) {
            setenv("POPDO_LANGUAGE", "en", 1)
            await MainActor.run {
                let found = Self.hints(Self.stuckReasons())
                #expect(ScrollHint.begin.strip(canUndo: false) { _ in }!.text == "Scroll down")   // 真的是英文
                #expect(found.faults == [])
                #expect(found.widened == ["reframed", "repeated"])
            }
        }
    }

    @Test(.enabled(if: Words.language == .zhHans && !Words.isLong)) func 像素数满千不加千分位() async throws {
        #expect(Ended(.locked, failure: nil, height: 12_480)?.detail == "已拼的 12480 像素高已保留。")
        let rig = try Rig(), task = try await rig.begin()
        await rig.grow(to: 300)
        await rig.grow(to: 500)
        rig.press("discard", on: "放弃这张长截图？")
        rig.side.press("取消")
        #expect(await task.value.error == .cancelled)
        #expect(rig.fakes.prompts.asked.map(\.detail) == ["已拼 1100 像素高，放弃后无法找回。"])
        await rig.close()
    }
    @Test func 英文的失败标题与原因() async {
        await #expect(processExitsWith: .success) {
            setenv("POPDO_LANGUAGE", "en", 1)
            try await Task { @MainActor in
                let start = try #require(ScrollComponent.manifest.actions.first { $0.id == ScrollComponent.start })
                #expect(start.title == "Scrolling Capture" && start.failureTitle == "Couldn’t Capture")
                #expect(Ended(.locked, failure: nil, height: 12_480)?.detail.contains("12480 pixels tall") == true)
                let rig = try Rig(), task = try await rig.prepare()
                rig.live.nextStartError = .failed(.capture, "No picture")
                rig.live.begin()
                #expect(await task.value.isSuccess && rig.fakes.prompts.asked.map(\.detail) == ["Screen capture failed."])
                await rig.close()
            }.value
        }
    }

    /// 默认与最窄的完成窗：最长的一句结果都折成两行，按钮完整；顶栏旁注写全。
    @Test func 英文的完成窗() async {
        await #expect(processExitsWith: .success) {
            setenv("POPDO_LANGUAGE", "en", 1)
            try await Task { @MainActor in
                let rig = try Rig(), result = try await rig.finished()
                let view = DoneView(result.picture, owner: rig.bench.ledger.host, note: "Too tall for one image. Save it in parts.")
                view.buttons = [FloatingBarButton("Save in Parts…", key: "⌘S") {}]
                view.toast = .init(.failure, "Couldn’t Finish “Recognize Text in Area”: The area is too large. Select a smaller one.", buttons: [.init("Dismiss", symbol: "xmark") {}])
                for size in [DoneView.size, CGSize(width: 640, height: 420)] {
                    _ = Offscreen.host(view, width: size.width, height: size.height)
                    view.needsLayout = true; view.layoutSubtreeIfNeeded()
                    let strip = try #require(view.subviews.lazy.compactMap { $0 as? StatusStrip }.first), text = try #require(Self.labels(strip).first { $0.stringValue == view.toast?.text })
                    strip.layoutSubtreeIfNeeded()
                    #expect(view.frame.width == size.width && strip.frame.minX >= LongOverview.width + 12 && strip.frame.maxX <= size.width - 12)
                    #expect(strip.frame.height == 56 && !Self.isCut(text), "\(size.width) \(strip.frame) \(text.frame)")
                    #expect(strip.keyStops.allSatisfy { strip.bounds.contains($0.frame) && $0.frame.minX >= text.frame.maxX - 2 })
                    let note = try #require(Self.labels(view).first { $0.stringValue.hasPrefix("Too tall") })
                    #expect(note.frame.width >= note.fittingSize.width, "旁注放不下：\(note.frame.width) < \(note.fittingSize.width)")
                }
                await rig.close()
            }.value
        }
    }
}
