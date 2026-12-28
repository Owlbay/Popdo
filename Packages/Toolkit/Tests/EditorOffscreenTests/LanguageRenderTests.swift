import AppKit
@testable import CaptureEditor
import Contracts
@_spi(Appearance) import Look
import SwiftUI
import Testing
import ToolkitTestSupport

private let editing = "Packages/Toolkit/Sources/Plugins/Capture/Editor", common = "Packages/Toolkit/Sources/Plugins/Capture/Common"

/// 整扇编辑窗口的内容，挪到不显示的窗口里画，所以没有红绿灯；顶栏让出红绿灯以后放不放得下，由 `英文界面的编辑窗口` 查。
@MainActor @Suite(.serialized, .enabled(if: Gallery.canDraw, "用 shots.sh 出图时才跑，拉长版还要传还没搬的目录")) struct 各语言出图 {
    /// 测试造的：标题、三个去处、选的文件。
    private static let made = ["图片 1", "OCR", "翻译", "钉住", "照片.heic", "仅供内部", "warning", "selected"]   // 后两个是系统给三角、对勾符号的默认名，标了不念

    private func draw(_ name: String, _ desk: Desk, width: CGFloat, from sources: [String] = [editing]) async throws {
        #expect(try Gallery.draw("EditorOffscreenTests-\(name)", from: sources, made: Self.made) {
            let root = desk.window.contentView!
            desk.window.contentView = nil
            let page = Offscreen.host(root, width: width, height: 500)
            LookState.refresh(page.window)
            return page
        } == [])
        await desk.close()
    }
    /// 选好工具，等样式条换成它的。
    private func desk(_ tool: Tool, width: CGFloat, image: (Int, Int) = (400, 300), isBrush: Bool = false) async throws -> Desk {
        let desk = try Desk(tool, width: width, image: image, offers: Offers.all)
        if tool == .crop { desk.drag(from: CGPoint(x: 50, y: 60), to: CGPoint(x: 250, y: 160)) }
        if isBrush { desk.canvas.style.isBrush = true }
        if tool == .watermark, width > 600 { desk.canvas.watermark.text = "仅供内部" }   // 窄的那张留着占位的字
        for _ in 0..<5 { try await Task.sleep(for: .milliseconds(10)); desk.layOut() }
        return desk
    }

    @Test func 工具() async throws {
        for tool in [Tool.select, .pen, .mosaic, .text, .number, .watermark, .crop] { try await draw("窗口-\(tool.rawValue)", desk(tool, width: 900), width: 900) }
        for tool in [Tool.pen, .mosaic, .watermark, .crop] { try await draw("窄窗口-\(tool.rawValue)", desk(tool, width: 600), width: 600) }
        try await draw("窄窗口-brush", desk(.mosaic, width: 600, isBrush: true), width: 600)
        try await draw("长图", desk(.mosaic, width: 750, image: (680, 5264)), width: 750, from: [editing, common])
        let copying = try await desk(.pen, width: 900)
        copying.canvas.isCopying = true
        for _ in 0..<5 { try await Task.sleep(for: .milliseconds(10)); copying.layOut() }
        try await draw("窗口-复制中", copying, width: 900)
    }

    /// 盖在贴图上的画布与旁边的工具条，是两扇窗，各画一张。
    @Test func 直接编辑() async throws {
        let spot = try PinSpot(), (editor, result) = try await spot.open()
        editor.draw()
        for tool in [Tool.arrow, .mosaic] {
            editor.canvas.select(tool)
            for _ in 0..<5 { try await Task.sleep(for: .milliseconds(10)); editor.tools.layoutSubtreeIfNeeded() }
            #expect(try Gallery.draw("EditorOffscreenTests-直接编辑-\(tool.rawValue)", from: [editing], made: Self.made) {
                let size = editor.bar.frame.size
                editor.bar.contentView = nil
                let page = Offscreen.host(editor.tools, width: size.width, height: size.height)
                LookState.refresh(page.window)
                return page
            } == [])
            editor.bar.contentView = editor.tools
        }
        let root = editor.panel.contentView!
        editor.panel.contentView = nil
        #expect(try Gallery.draw("EditorOffscreenTests-直接编辑-画布", from: [editing], made: Self.made) { Offscreen.host(root, width: spot.frame.width, height: spot.frame.height) } == [])
        editor.done(); try? await result.value.get().release()
        try await spot.close()
    }

    /// 小贴图旁的水印条：屏幕够宽的，和窄到要收紧的。
    @Test(arguments: [1440, 700] as [CGFloat]) func 直接编辑加水印(_ width: CGFloat) async throws {
        let spot = try PinSpot(CGRect(x: 100, y: 300, width: 60, height: 45))
        spot.area.size.width = width
        spot.component.styles.watermark.text = "仅供内部"
        let (editor, result) = try await spot.open()
        editor.canvas.select(Tool.watermark)
        for _ in 0..<5 { try await Task.sleep(for: .milliseconds(10)); editor.tools.layoutSubtreeIfNeeded() }
        #expect(try Gallery.draw("EditorOffscreenTests-直接编辑-watermark-\(Int(width))", from: [editing], made: Self.made) {
            let size = editor.bar.frame.size
            editor.bar.contentView = nil
            let page = Offscreen.host(editor.tools, width: size.width, height: size.height)
            LookState.refresh(page.window)
            return page
        } == [])
        editor.done(); try? await result.value.get().release()
        try await spot.close()
    }

    @Test(arguments: [900, 600] as [CGFloat]) func 结果提示(_ width: CGFloat) async throws {
        let cases: [(String, (Desk) -> Void)] = [
            ("复制好了", { $0.editor.copyImage() }),
            ("磁盘已满", { $0.files.error = .failed(.diskFull, "磁盘已满"); $0.editor.save() }),
            ("没有权限", { $0.files.error = .needsPermission(.screenCapture); $0.editor.save() }),
            ("打不开", { desk in
                desk.editor.chooseFile = { URL(filePath: "/照片.heic") }
                desk.editor.openAnother = { image, _ throws(ActionError) in image.release(); throw .failed(.file, "照片.heic") }
                desk.editor.pickImage()
            }),
            ("没有图片", { $0.editor.openClipboard() }),
            ("没有交出去", { $0.handoff.error = .busy(nil, nil); $0.editor.handOff(Offers.pin) }),
        ]
        for (name, run) in cases {
            let desk = try await desk(.pen, width: width)
            run(desk)
            #expect(await eventually { desk.layOut(); return desk.canvas.notice != nil }, "\(name)")
            for _ in 0..<5 { try await Task.sleep(for: .milliseconds(10)); desk.layOut() }
            try await draw("\(width == 600 ? "窄窗口" : "窗口")提示-\(name)", desk, width: width)
        }
    }

    /// 画不进图里的：菜单、快捷键页上的名称、旁白念的。
    @Test func 清单() async throws {
        let narrow = try await desk(.pen, width: 600), stage = narrow.window.contentView!.subviews.lazy.compactMap { $0 as? Stage }.first!
        narrow.canvas.liveOffers = [ActionDescriptor(id: "test.live", title: "钉住")]
        let menus = [narrow.bar.menu(), stage.subviews.lazy.compactMap { $0 as? ZoomBar }.first!.menu()].flatMap(\.items).filter { !$0.isSeparatorItem }.map(\.title)
        var lines = menus + Tool.allCases.flatMap { tool in Style.tiers(tool).map(\.title) }
        narrow.drag(from: CGPoint(x: 20, y: 20), to: CGPoint(x: 120, y: 90))
        lines.append(narrow.editor.view.accessibilityValue() as? String ?? "")
        narrow.canvas.select(.number)
        narrow.drag(from: CGPoint(x: 200, y: 200), to: CGPoint(x: 200, y: 200))
        narrow.canvas.select(narrow.canvas.document.marks.last?.id)
        lines.append(narrow.editor.view.accessibilityValue() as? String ?? "")
        lines += [narrow.editor.view.accessibilityHelp() ?? "", narrow.editor.unsaved?.detail ?? ""]
        let manifest = EditorComponent.manifest, keys = [manifest.title, manifest.summary] + manifest.actions.map(\.title)
        for (name, lines) in [("清单", lines), ("快捷键", keys)] {
            #expect(try Gallery.draw("EditorOffscreenTests-\(name)", from: [editing], made: Self.made) {
                Offscreen.host(VStack(alignment: .leading, spacing: 4) { ForEach(Array(lines.enumerated()), id: \.offset) { Text(verbatim: $0.element) } }.padding(16).frame(width: 640, alignment: .leading))
            } == [])
        }
        await narrow.close()
    }
}
