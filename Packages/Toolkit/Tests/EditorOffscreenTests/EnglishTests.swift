import AppKit
@testable import CaptureEditor
import Contracts
import Look
import SwiftUI
import Testing
import ToolkitTestSupport
import Words

/// 英文比中文长，最窄的窗口里也要放得下。界面语言一个进程只定一次，另起一个英文的来量。
@MainActor @Suite(.serialized) struct 英文界面的编辑窗口 {
    /// 600 宽时各条的毛病，没有就是空的。`isLong` 是英文。
    private static func faults(isLong: Bool) async throws -> [String] {
        var found: [String] = []
        for (tool, isBrush) in [(Tool.pen, false), (.text, false), (.mosaic, false), (.mosaic, true), (.watermark, false), (.crop, false)] {
            let desk = try Desk(tool, width: 600, offers: Offers.all)
            if isBrush { desk.canvas.style.isBrush = true }
            for _ in 0..<5 { try await Task.sleep(for: .milliseconds(10)); desk.layOut() }
            let bar = desk.bar, frames = bar.subviews.filter { !$0.isHidden }.map(\.frame).sorted { $0.minX < $1.minX }
            if !frames.allSatisfy(bar.bounds.contains) || zip(frames, frames.dropFirst()).contains(where: { $0.maxX > $1.minX }) { found.append("\(tool) 顶栏：\(frames)") }
            let stage = desk.window.contentView!.subviews.lazy.compactMap { $0 as? Stage }.first!, plate = stage.subviews.lazy.compactMap { $0 as? FloatingPlate }.first!
            if plate.isHidden || plate.frame.minX < 14 || plate.frame.maxX > 586 { found.append("\(tool) 样式条：\(plate.frame)") }
            // 只有英文、带三档粗细的那一条放不下，把「可能被还原」收成图标；英文的水印条缩短文字框。
            if plate.subviews.lazy.compactMap({ $0 as? NSHostingView<StyleBar> }).first!.rootView.isTight != (isLong && (isBrush || tool == .watermark)) { found.append("\(tool) 收不收短不对：\(plate.frame)") }
            func field(_ view: NSView) -> NSTextField? { view as? WatermarkText.Field ?? view.subviews.lazy.compactMap(field).first }
            if tool == .watermark {   // 占位的字不能被框截掉；文字格左右各留 2 点
                let box = try #require(field(plate)), room = box.cell!.drawingRect(forBounds: box.bounds).width - 4
                let need = try #require(box.placeholderAttributedString).size().width
                if need > room { found.append("占位的字要 \(need)，只有 \(room)") }
            }
            await desk.close()
        }
        // 按钮最多的一条提示：字没有被截掉，不碰右边的缩放条。
        let desk = try Desk(.pen, width: 600)
        desk.files.error = .failed(.diskFull, "")
        desk.editor.save()
        let stage = desk.window.contentView!.subviews.lazy.compactMap { $0 as? Stage }.first!
        func notice() -> NoticeBar? { stage.subviews.lazy.compactMap { $0 as? NoticeBar }.first }
        _ = await eventually { desk.layOut(); return notice() != nil }
        let bar = try #require(notice()), zoom = stage.subviews.lazy.compactMap { $0 as? ZoomBar }.first!
        if bar.isCut(in: bar.room) || bar.frame.minX < 14 || bar.frame.maxX > zoom.frame.minX - 10 { found.append("提示：\(bar.frame)") }
        if abs(bar.frame.midX - 300) > 1, !isLong { found.append("中文的提示不居中") }
        await desk.close()
        return found
    }
    @Test(.enabled(if: Words.language == .zhHans && !Words.isLong)) func 中文600宽_马赛克条照旧写着字() async throws { #expect(try await Self.faults(isLong: false) == []) }
    @Test func 英文600宽_顶栏和样式条都不超出() async {
        await #expect(processExitsWith: .success) {
            setenv("POPDO_LANGUAGE", "en", 1)
            #expect(Tool.crop.title == "Crop")   // 真的是英文，不是中文量出来的
            let found = try await Self.faults(isLong: true)
            #expect(found == [])
        }
    }

    /// 涂抹条在各种宽度下的样子，拉宽再拉窄各量一遍：先收紧间距，还放不下才把字收成图标。
    private static func shapes(_ widths: [CGFloat]) async throws -> [String] {
        let desk = try Desk(.mosaic, width: widths[0], offers: Offers.all)
        desk.canvas.style.isBrush = true
        let stage = desk.window.contentView!.subviews.lazy.compactMap { $0 as? Stage }.first!, plate = stage.subviews.lazy.compactMap { $0 as? FloatingPlate }.first!
        let bar = plate.subviews.lazy.compactMap { $0 as? NSHostingView<StyleBar> }.first!
        var found: [String] = []
        for width in widths + widths.reversed() {
            desk.resize(width)
            for _ in 0..<3 { try await Task.sleep(for: .milliseconds(10)); desk.layOut() }
            let fits = stage.bounds.width == width && plate.frame.minX >= 14 && plate.frame.maxX <= width - 14
            found.append("\(Int(width)) \(bar.rootView.isCompact ? "收紧" : "平时")\(bar.rootView.isTight ? "图标" : "字")\(fits ? "" : " 超出 \(plate.frame)")")
        }
        await desk.close()
        return found
    }
    @Test(.enabled(if: Words.language == .zhHans && !Words.isLong)) func 中文涂抹条_700起照旧不收紧() async throws {
        let up = ["600 收紧字", "699 收紧字", "700 平时字", "720 平时字", "760 平时字"]
        #expect(try await Self.shapes([600, 699, 700, 720, 760]) == up + up.reversed())
    }
    @Test func 英文涂抹条_先收紧再收成图标() async {
        await #expect(processExitsWith: .success) {
            setenv("POPDO_LANGUAGE", "en", 1)
            let up = ["600 收紧图标", "690 收紧字", "700 收紧字", "720 收紧字", "760 平时字"]
            let found = try await Self.shapes([600, 690, 700, 720, 760])
            #expect(found == up + up.reversed())
        }
    }

    /// 关窗要丢的是修改，不是图片。
    @Test(.enabled(if: Words.language == .zhHans && !Words.isLong)) func 中文关窗的询问() { #expect(EditorController.unsavedDetail == "不保存就会丢失。") }
    @Test func 英文关窗的询问() async {
        await #expect(processExitsWith: .success) {
            setenv("POPDO_LANGUAGE", "en", 1)
            await MainActor.run { #expect(EditorController.unsavedDetail == "Your changes will be lost if you don’t save them.") }
        }
    }

    /// 默认文件名跟界面语言，日期部分不变。
    private static func isNamed(_ prefix: String) throws -> Bool { EditorComponent.fileName().wholeMatch(of: try Regex("\(prefix) \\d{4}-\\d\\d-\\d\\d \\d\\d\\.\\d\\d\\.\\d\\d")) != nil }
    @Test(.enabled(if: Words.language == .zhHans && !Words.isLong)) func 中文文件名() throws { #expect(try Self.isNamed("截图")) }
    @Test func 英文文件名() async {
        await #expect(processExitsWith: .success) {
            setenv("POPDO_LANGUAGE", "en", 1)
            let isNamed = try await MainActor.run { try Self.isNamed("Screenshot") }
            #expect(isNamed)
        }
    }
}
