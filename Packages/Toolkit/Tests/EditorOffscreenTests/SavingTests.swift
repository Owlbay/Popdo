import AppKit
@testable import CaptureEditor
import Contracts
import Testing
import ToolkitTestSupport

@MainActor @Suite(.serialized) struct 编辑窗口的保存 {
    /// 版本或文档一变，逐项处理窗就找不到这一项，会把没存成的图说成「已处理」。
    @Test func 裁剪没确认就保存_取消或失败时画布和版本都不变_存成才裁() async throws {
        let desk = try Desk(.crop), crop = CGRect(x: 50, y: 60, width: 200, height: 100)
        desk.drag(from: crop.origin, to: CGPoint(x: crop.maxX, y: crop.maxY))
        let item = try #require(desk.editor.unsaved), before = desk.canvas.document
        for error in [ActionError.cancelled, .failed(.diskFull, "磁盘已满")] {
            desk.files.error = error
            await #expect(throws: error) { try await item.save() }
            #expect(item.id.isCurrent && desk.editor.unsaved?.id == item.id && desk.canvas.cropping == crop && desk.canvas.document == before && !desk.canvas.canRedo)
        }
        desk.files.error = nil
        try await item.save()
        #expect(desk.files.saved.map(\.width) == [200] && desk.files.saved.map(\.height) == [100])
        #expect(!desk.canvas.isCropping && desk.canvas.document.crop == crop && desk.editor.unsaved == nil && item.savedLocation() != nil)
        await desk.close()
    }
    /// 存好的那一项要从清单里消失，否则逐项处理窗和运行时会说它没有保存成功；眼前的算新的一项，接着再问。
    @Test(arguments: ["拖动", "按 Esc 取消"]) func 保存期间又动了裁剪框_存好的算存好_眼前的另算一项(_ step: String) async throws {
        let desk = try Desk(.crop), panel = Gate(), other = CGRect(x: 10, y: 10, width: 90, height: 80)
        desk.drag(from: CGPoint(x: 50, y: 60), to: CGPoint(x: 250, y: 160))
        desk.files.panel = panel
        let item = try #require(desk.editor.unsaved), saving = Task { try await item.save() }
        #expect(await eventually { panel.arrivals == 1 })
        if step == "拖动" { desk.canvas.previewCrop(other) } else { desk.press(.escape) }
        #expect(desk.canvas.cropping == (step == "拖动" ? other : nil) && item.id.isCurrent)
        panel.open(); try await saving.value
        #expect(desk.files.saved.map(\.width) == [200] && desk.canvas.cropping == (step == "拖动" ? other : nil) && desk.canvas.isDirty && item.savedLocation() == nil)
        let next = try #require(desk.editor.unsaved)
        #expect(next.id != item.id)
        try await next.save()
        #expect(desk.files.saved.map(\.width) == [200, step == "拖动" ? 90 : 400] && desk.editor.unsaved == nil && next.savedLocation() != nil)
        await desk.close()
    }
    /// 又画了东西时版本已经变过，存好后不能再变一次：跟着新版本走的译文会无故作废。
    @Test func 保存期间又画了一笔_版本只变那一次() async throws {
        let desk = try Desk(), panel = Gate()
        desk.drag(from: CGPoint(x: 20, y: 20), to: CGPoint(x: 120, y: 90))
        desk.files.panel = panel
        let item = try #require(desk.editor.unsaved), saving = Task { try await item.save() }
        #expect(await eventually { panel.arrivals == 1 })
        desk.drag(from: CGPoint(x: 20, y: 120), to: CGPoint(x: 120, y: 190))
        let drawn = desk.canvas.source.current
        panel.open(); try await saving.value
        #expect(drawn != item.id && drawn.isCurrent && desk.editor.unsaved?.id == drawn)
        await desk.close()
    }
    @Test func 保存面板收起后_说它还开着的提示也撤掉() async throws {
        let desk = try Desk(), panel = Gate()
        desk.drag(from: CGPoint(x: 20, y: 20), to: CGPoint(x: 120, y: 90))
        desk.files.panel = panel; desk.files.error = .cancelled
        desk.editor.save(); #expect(await eventually { panel.arrivals == 1 })
        desk.editor.requestClose()
        #expect(await eventually { desk.canvas.notice?.text == "保存面板还开着" })
        panel.open()
        #expect(await eventually { desk.canvas.notice == nil })
        #expect(!desk.editor.isClosed && desk.canvas.isDirty)
        await desk.close()
    }
    @Test func 从没保存的那一行打开_窗口到最前_关掉以后不再弹出来() async throws {
        let desk = try Desk(); var times = 0
        desk.editor.bringForward = { times += 1 }
        desk.drag(from: CGPoint(x: 20, y: 20), to: CGPoint(x: 120, y: 90))
        let item = try #require(desk.editor.unsaved)
        item.reveal(); #expect(times == 1 && desk.editor.unsaved?.id == item.id)
        await desk.close()
        item.reveal(); #expect(times == 1)
    }
}

@Suite struct 截图工具栏上的标注工具 {
    @Test func 都归在标注一组_首层与更多各按规格的次序() {
        let markup = EditorComponent.manifest.actions.filter { $0.placement.group == .markup }.sorted { $0.placement.order < $1.placement.order }
        #expect(markup.filter { $0.placement.tier == .primary }.map(\.title) == ["画笔", "荧光笔", "马赛克", "遮挡"])
        #expect(markup.filter { $0.placement.tier == .more }.map(\.title) == ["箭头", "直线", "矩形", "椭圆", "文字", "编号", "水印", "裁剪", "测量", "聚光", "高斯模糊", "用「照片」清理", "智能抠图", "移除水印"])
        #expect(markup.allSatisfy { $0.entries == [.selectionToolbar] } && EditorComponent.manifest.symbol == "pencil")
    }
}
