import AppKit
@testable import CaptureEditor
import Contracts
import Testing
import ToolkitTestSupport

/// 只用键盘走到顶栏与浮条（HST-07、B27）。不论系统的「键盘导航」开没开都一样。
@MainActor @Suite(.serialized) struct 编辑窗口的键盘焦点 {
    private static let tools = ["选择", "画笔", "荧光笔", "马赛克", "遮挡", "箭头", "矩形", "文字", "编号", "裁剪"]

    @Test func Tab从画布走过顶栏_样式条_缩放条再回来_反向也行() async throws {
        let desk = try await Desk.ready()
        let colors = ["红色", "橙色", "黄色", "绿色", "蓝色", "紫色", "黑色", "白色"]
        #expect(desk.tab(to: "画布") == Self.tools + ["钉住", "更多", "复制"] + colors + ["细", "中", "粗", "缩小", "缩放 100%", "放大", "画布"])   // 不可用的撤销、重做跳过
        #expect(desk.tab(to: "钉住", .shift).prefix(3) == ["放大", "缩放 100%", "缩小"])
        for name in colors + ["细", "中", "粗"] { desk.tab(to: name); #expect((desk.window.firstResponder as? NSControl)?.toolTip == name) }   // 圆点上没有字，悬停时也要说得出（B27）
        await desk.close()
    }
    @Test func 停在钉住上按空格或回车就交出去_按住不放只算一次() async throws {
        for key in [Key.space, .enter] {
            let desk = try await Desk.ready()
            desk.tab(to: "钉住")
            desk.press(key); desk.press(key, isRepeat: true)
            #expect(await eventually { desk.canvas.delivering == nil && desk.handoff.performed == ["test.pin"] })
            await desk.close()
        }
    }
    @Test func 窄窗口里钉住收进更多_更多走得到_菜单里点得了() async throws {
        let desk = try await Desk.ready(width: 600)
        let passed = desk.tab(to: "更多")
        #expect(passed.last == "更多" && !passed.contains("钉住"))
        let item = try #require(desk.bar.menu().items.first { $0.title == "钉住" })
        #expect(item.isEnabled)
        _ = try #require(item.target).perform(item.action, with: item)
        #expect(await eventually { desk.handoff.performed == ["test.pin"] })
        await desk.close()
    }
    @Test func Esc先回画布_选中的还在_再按才逐层退出() async throws {
        let desk = try await Desk.ready()
        var closes = 0
        desk.editor.view.onEscape = { closes += 1 }
        desk.drag(from: CGPoint(x: 20, y: 20), to: CGPoint(x: 120, y: 90))
        #expect(desk.canvas.selection != nil)
        desk.tab(to: "蓝色"); desk.press(.space)
        #expect(desk.canvas.document.marks.first?.ink == .blue && desk.focus == "蓝色")
        desk.press(.escape); #expect(desk.focus == "画布" && desk.canvas.selection != nil && closes == 0)
        desk.press(.escape); #expect(desk.canvas.selection == nil && closes == 0)
        desk.press(.escape); #expect(closes == 1)
        await desk.close()
    }
    @Test func 从顶栏选裁剪_Esc回画布裁剪还在_裁剪条上的取消按Esc就取消() async throws {
        let desk = try await Desk.ready()
        desk.tab(to: "裁剪"); desk.press(.enter)
        #expect(desk.canvas.isCropping)
        desk.press(.escape); #expect(desk.focus == "画布" && desk.canvas.isCropping)
        #expect(await eventually { desk.layOut(); return desk.tab(to: "取消").last == "取消" })
        desk.press(.escape); #expect(!desk.canvas.isCropping && desk.window.firstResponder === desk.editor.view)
        await desk.close()
    }
    @Test func 正在打字时Tab归文字_Esc先结束输入() async throws {
        let desk = try await Desk.ready(.text)
        desk.drag(from: CGPoint(x: 30, y: 30), to: CGPoint(x: 30, y: 30))
        #expect(desk.focus == "文字")
        desk.press(.tab); desk.press(.space); desk.press(.enter)
        #expect(desk.focus == "文字" && desk.editor.view.typingView?.string == "\t \n")
        desk.press(.escape); #expect(desk.focus == "画布" && desk.canvas.typing == nil)
        await desk.close()
    }
    @Test func 焦点框贴着停留的按钮_离开_停用后就没有() async throws {
        let desk = try await Desk.ready()
        desk.drag(from: CGPoint(x: 20, y: 20), to: CGPoint(x: 120, y: 90))
        #expect(desk.ringed == nil)
        #expect(await eventually { desk.window.makeFirstResponder(desk.editor.view); return desk.tab(to: "撤销").last == "撤销" })
        let isDrawn = !NSApp.isFullKeyboardAccessEnabled                                // 开了由系统画
        #expect(desk.ringed === (isDrawn ? desk.window.firstResponder : nil))
        desk.press(.space)                                                               // 撤到头，按钮随即停用
        #expect(await eventually { ["窗口", "画布"].contains(desk.focus) })
        #expect(desk.ringed == nil && desk.canvas.document.marks.isEmpty)
        desk.press(.tab); #expect(desk.focus == "选择" && (desk.ringed != nil) == isDrawn)  // 键盘没有丢，从头接着走
        desk.press(.escape); #expect(desk.ringed == nil)
        await desk.close()
    }
    @Test func 用过键盘焦点再关掉_窗口与画布都放得掉() async throws {
        weak var editor: EditorController?, canvas: Canvas?, window: NSWindow?
        try await {
            let desk = try await Desk.ready(.mosaic)
            desk.tab(to: "块大小")
            editor = desk.editor; canvas = desk.canvas; window = desk.window
            await desk.close()
        }()
        #expect(await eventually { editor == nil && canvas == nil && window == nil })
    }
    @Test func 马赛克条上的方式与块大小也能用键盘调() async throws {
        let desk = try await Desk.ready(.mosaic)
        #expect(desk.tab(to: "块大小").suffix(2) == ["方式", "块大小"])
        let block = desk.canvas.style.block
        (desk.window.firstResponder as? NSSlider)?.moveRight(nil)                         // 真的按 → 要窗口拿着键盘，见 CaptureEditorTests
        #expect(desk.canvas.style.block > block && desk.focus == "块大小")
        desk.press(.tab, .shift); desk.press(.space); #expect(desk.canvas.style.isBrush)
        desk.press(.enter); #expect(!desk.canvas.style.isBrush)
        await desk.close()
    }
}
