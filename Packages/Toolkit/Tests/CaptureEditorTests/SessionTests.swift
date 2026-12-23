import AppKit
@testable import CaptureEditor
import Contracts
import CoreGraphics
import Foundation
import Testing
import ToolkitTestSupport
import Vision

extension 画布窗口 {
    /// 打开、复制、保存、交接、关闭与停用。
    @MainActor @Suite struct 画布会话 {
        let studio = Studio()
        var bench: Bench { studio.bench }
        static let account = "zhangsan@example.com"
        /// 账号在 `box` 里。
        static let box = CGRect(x: 60, y: 60, width: 640, height: 80)
        static func form() -> CGImage {
            picture(800, 260) { context in
                NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
                let font = [NSAttributedString.Key.font: NSFont.systemFont(ofSize: 44), .foregroundColor: NSColor.black]
                (account as NSString).draw(at: CGPoint(x: 80, y: 72), withAttributes: font)
                ("Login failed" as NSString).draw(at: CGPoint(x: 80, y: 170), withAttributes: font)
                NSGraphicsContext.current = nil
            }
        }
        func read(_ image: CGImage) async throws -> String {
            var request = RecognizeTextRequest()
            request.recognitionLevel = .accurate
            return try await request.perform(on: image).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
        }
        func masked() async throws -> EditorController {
            let editor = try await studio.open(Self.form(), scale: 2, tool: .redact)
            let box = Self.box
            editor.drag((box.minX, box.minY), (300, 100), (box.maxX, box.maxY))
            return editor
        }
        func idle(_ editor: EditorController) async -> Bool { await eventually { editor.canvas.busy == nil } }

        // MARK: 安全
        @Test func 复制_保存_交接出去的图都读不出账号_也不带底图引用() async throws {
            #expect(try await read(Self.form()).contains(Self.account))                        // 原图确实认得出来
            var handed: CGImage?, holders: Set<String> = []
            Receiver.script.perform = { call, _ throws(ActionError) in
                if case .image(let ref) = call.input { handed = try ref.cgImage(); holders = Set(self.bench.ledger.entries().flatMap(\.holders).map { "\($0.component)" }) }
                return .empty
            }
            let editor = try await masked(), original = try editor.canvas.backdrop.base.cgImage()
            editor.copyImage(); #expect(await idle(editor))
            editor.save(); #expect(await eventually { bench.files.saved.count == 1 })
            editor.handOff(try #require(editor.canvas.offers.first { $0.id == "receiver.take" })); #expect(await idle(editor))
            for image in [bench.clipboard.image, bench.files.saved.first, handed] {
                let image = try #require(image)
                #expect(image.width == 800 && image !== original)
                let text = try await read(image)
                #expect(text.contains("Login") && !text.contains("zhang") && !text.contains("example"))
                for (x, y) in [(60, 60), (300, 100), (699, 139)] { #expect(TestImage.pixel(image, x, y) == [0, 0, 0, 255]) }
            }
            #expect(!holders.isEmpty)
            try await studio.close()
        }
        @Test func 导出后再编辑_已经交出去的那份不变() async throws {
            var ref: ImageRef?
            let gate = Gate()
            Receiver.script.perform = { call, _ throws(ActionError) in
                if case .image(let image) = call.input { ref = image }
                await gate.wait()
                return .empty
            }
            let editor = try await masked()
            editor.handOff(try #require(editor.canvas.offers.first { $0.id == "receiver.take" }))
            #expect(await eventually { ref != nil })
            let before = bytes(try #require(try ref?.cgImage()))
            editor.undo()                                                                       // 去掉遮挡
            #expect(editor.marks.isEmpty)
            #expect(bytes(try #require(try ref?.cgImage())) == before)
            gate.open(); #expect(await idle(editor))
            #expect(editor.canvas.notice?.isFailure == false)
            try await studio.close()
        }
        /// EDT-06：编辑之后，按旧图做的识别、译文作废，重新交接的是新图。
        @Test func 编辑_撤销_关闭都让旧识别失效() async throws {
            for step in ["编辑", "撤销", "关闭"] {
                var version: ContentVersion?
                let gate = Gate()
                Receiver.script.perform = { call, _ throws(ActionError) in version = call.version; await gate.wait(); return .text("旧识别") }
                let editor = try await masked()
                editor.handOff(try #require(editor.canvas.offers.first { $0.id == "receiver.follow" }))
                #expect(await eventually { version != nil })
                #expect(version?.isCurrent == true)
                switch step {
                case "编辑": editor.drag((100, 180), (200, 220))
                case "撤销": editor.undo()
                default: editor.close()
                }
                #expect(version?.isCurrent == false, "\(step)")
                gate.open(); #expect(await idle(editor))
                if step != "关闭" { #expect(editor.canvas.notice == .init(text: "没有完成「识字」：图像刚才又有改动，请再试一次", isFailure: true)) }
            }
            try await studio.close()
        }

        // MARK: 复制
        @Test func 复制并继续_窗口_标注与撤销都在_仍算未保存() async throws {
            let editor = try await masked()
            editor.press("c", .command)
            #expect(await idle(editor))
            if bench.clipboard.writes.isEmpty { editor.copyImage(); #expect(await idle(editor)) }   // 测试进程没有主菜单，⌘C 的分发由 AppTests 覆盖
            #expect(bench.clipboard.writes == [.image] && !editor.isClosed && editor.window.isVisible)
            #expect(editor.canvas.notice == .init(text: "已复制，可以继续编辑") && editor.canvas.isDirty)
            editor.undo(); #expect(editor.marks.isEmpty)
            editor.redo(); editor.canvas.select(Tool.pen); editor.drag((10, 10), (50, 20)); editor.copyImage()
            #expect(await idle(editor)); #expect(bench.clipboard.writes.count == 2)
            try await studio.close()
        }
        @Test func 连点复制只写一次_改了再复制只留最后一次() async throws {
            let editor = try await masked()
            editor.copyImage(); editor.copyImage(); editor.copyImage()
            #expect(await idle(editor)); #expect(bench.clipboard.writes.count == 1)
            editor.undo(); editor.copyImage(); editor.redo(); editor.copyImage()
            #expect(await idle(editor)); #expect(bench.clipboard.writes.count == 2)
            #expect(TestImage.pixel(try #require(bench.clipboard.image), 300, 100) == [0, 0, 0, 255])
            try await studio.close()
        }
        @Test func 复制失败说明原因并保留画布_复制并关闭失败也不关() async throws {
            let editor = try await masked()
            bench.clipboard.error = .failed(.clipboard, "剪贴板正被占用，请重试")
            editor.copyAndClose()
            #expect(await eventually { editor.canvas.notice?.isFailure == true })
            #expect(editor.canvas.notice?.text == "没有复制：剪贴板正被占用，请重试" && !editor.isClosed && editor.marks.count == 1)
            bench.clipboard.error = nil
            editor.copyAndClose()
            #expect(await eventually { editor.isClosed })
            #expect(bench.clipboard.writes == [.image] && studio.editors.isEmpty)
            try await studio.close()
        }

        // MARK: 保存与关闭
        @Test func 保存取消或失败都留着编辑状态_保存后不再算未保存() async throws {
            let editor = try await masked(), marks = editor.marks
            bench.files.error = .cancelled
            editor.save(); try await Task.sleep(for: .milliseconds(100))
            #expect(editor.marks == marks && editor.canvas.isDirty && editor.canvas.notice == nil && editor.canvas.canUndo)
            bench.files.error = .failed(.file, "磁盘空间不足")
            editor.save(); #expect(await eventually { editor.canvas.notice?.isFailure == true })
            #expect(editor.canvas.notice?.text == "没有保存：磁盘空间不足" && editor.marks == marks && editor.canvas.isDirty)
            bench.files.error = nil
            editor.save(); #expect(await eventually { !editor.canvas.isDirty })
            #expect(editor.canvas.notice?.text == "已保存" && !editor.isClosed)
            editor.undo(); #expect(editor.canvas.isDirty); editor.redo(); #expect(!editor.canvas.isDirty)
            editor.requestClose(); #expect(await eventually { editor.isClosed })                // 已保存就不再问
            try await studio.close()
        }
        @Test func 关闭时三种选择_取消保存面板也不关() async throws {
            let editor = try await masked()
            func ask() async { #expect(await eventually { if editor.window.attachedSheet == nil { editor.requestClose() }; return editor.window.attachedSheet != nil }) }
            await ask(); try editor.answer("取消")
            #expect(await eventually { editor.window.attachedSheet == nil }); #expect(!editor.isClosed)
            bench.files.error = .cancelled
            await ask(); try editor.answer("保存…")
            #expect(await eventually { editor.window.attachedSheet == nil }); try await Task.sleep(for: .milliseconds(100))
            #expect(!editor.isClosed && editor.marks.count == 1 && editor.canvas.isDirty)
            bench.files.error = nil
            await ask(); try editor.answer("保存…")
            #expect(await eventually { editor.isClosed }); #expect(bench.files.saved.count == 1)

            let other = try await masked()
            #expect(await eventually { if other.window.attachedSheet == nil { other.requestClose() }; return other.window.attachedSheet != nil })
            try other.answer("不保存")
            #expect(await eventually { other.isClosed }); #expect(bench.files.saved.count == 1)
            try await studio.close()
        }
        @Test func 没有修改直接关_正在输入的文字也算修改() async throws {
            let clean = try await studio.open(tool: .text)
            clean.press("V"); clean.press(.escape)
            #expect(await eventually { clean.isClosed })
            let typing = try await studio.open(tool: .text)
            typing.click(30, 30); typing.typeText("还没写完")
            #expect(typing.canvas.isDirty && studio.bench.instance(EditorComponent.self)?.unsaved.count == 1)
            typing.requestClose()
            #expect(await eventually { typing.window.attachedSheet != nil })
            try typing.answer("取消")
            #expect(typing.marks.count == 1)
            try await studio.close()
        }
        @Test func 保存期间又改了_关闭不当成已保存() async throws {
            let editor = try await masked()
            bench.files.panel = Gate()
            editor.save()
            #expect(await eventually { bench.files.panel?.arrivals == 1 })
            editor.canvas.select(Tool.pen); editor.drag((10, 10), (60, 30))
            editor.requestClose()
            #expect(await eventually { editor.canvas.notice?.isFailure == true }); #expect(!editor.isClosed)
            bench.files.panel?.open()
            #expect(await eventually { bench.files.saved.count == 1 }); try await Task.sleep(for: .milliseconds(20))
            #expect(editor.canvas.isDirty)
            try await studio.close()
        }

        // MARK: 关窗与途中的工作
        /// 接收方一直不返回：交出去之后，来源就能照常编辑、复制和关闭。
        @Test func 接收方迟迟不返回_不拖住关闭_也不挡住复制的结果() async throws {
            let gate = Gate()
            var received: ImageRef?, calls = 0
            Receiver.script.perform = { call, _ throws(ActionError) in
                calls += 1
                if case .image(let image) = call.input { received = image }
                await gate.wait()
                return .empty
            }
            let editor = try await studio.open(Self.form(), tool: .redact)
            editor.handOff(editor.canvas.offers[0])
            #expect(await eventually { gate.arrivals == 1 })
            editor.copyImage()
            #expect(await eventually { editor.canvas.notice?.text == "已复制，可以继续编辑" })
            #expect(editor.canvas.delivering == "正在交给「收图」…" && editor.canvas.busy != nil)   // 进度还在，按钮也仍不可点
            editor.requestClose()
            #expect(await eventually { editor.isClosed })
            #expect(await eventually { bench.ledger.entries(of: "capture.editor").isEmpty })
            #expect(try received?.cgImage().width == 800)                                       // 对方那份不受影响
            #expect(calls == 1)
            gate.open(); received = nil
            try await studio.close()
        }
        /// 关闭与交接同时发生：图像要先交到对方手里。
        @Test func 刚点交接就关闭_对方仍收到图() async throws {
            var received = 0
            let gate = Gate()
            Receiver.script.perform = { call, _ throws(ActionError) in if case .image = call.input { received += 1 }; await gate.wait(); return .empty }
            let editor = try await studio.open(Self.form())
            editor.handOff(editor.canvas.offers[0]); editor.requestClose()
            #expect(await eventually { editor.isClosed }); #expect(await eventually { received == 1 })
            gate.open()
            try await studio.close()
        }
        @Test func 交接没被受理就留在画布_对方自己取消则照常关闭_不看旧提示() async throws {
            let editor = try await studio.open(Self.form()), offer = editor.canvas.offers[0]
            try await bench.runtime.disable(["test.receiver"])
            editor.handOff(offer); editor.requestClose()
            #expect(await eventually { editor.canvas.notice?.isFailure == true }); try await Task.sleep(for: .milliseconds(20))
            #expect(!editor.isClosed && editor.canvas.notice?.text == "没有完成「收图」：这项功能没有启用")
            try bench.runtime.enable(["test.receiver"])

            let gate = Gate()
            Receiver.script.perform = { _, _ throws(ActionError) in await gate.wait(); throw .cancelled }
            bench.clipboard.error = .failed(.clipboard, "被占用")
            editor.handOff(offer); editor.copyImage()
            #expect(await eventually { editor.canvas.notice?.isFailure == true && gate.arrivals == 1 })
            gate.open(); editor.requestClose()
            #expect(await eventually { editor.isClosed })
            try await studio.close()
        }
        @Test func 实时预览开着也能关窗() async throws {
            let gate = Gate()
            Receiver.script.perform = { _, _ throws(ActionError) in await gate.wait(); return .empty }
            let target = ScreenTarget.region(CGRect(x: 0, y: 0, width: 80, height: 60), on: .init(id: 1, uuid: "屏", pixelWidth: 3000, pixelHeight: 2000, scale: 2))
            let editor = try await studio.open(target: target)
            editor.startLive(try #require(editor.canvas.liveOffers.first))
            #expect(await eventually { gate.arrivals == 1 })
            editor.requestClose()
            #expect(await eventually { editor.isClosed })
            gate.open()
            try await studio.close()
        }
        @Test func 裁剪后交接_位置跟着缩小() async throws {
            var targets: [ScreenTarget?] = []
            Receiver.script.perform = { call, _ throws(ActionError) in targets.append(call.target); return .empty }
            let display = ScreenTarget.Display(id: 1, uuid: "屏", pixelWidth: 3000, pixelHeight: 2000, scale: 2)
            let editor = try await studio.open(picture(400, 300), scale: 2, tool: .crop, target: .region(CGRect(x: 100, y: 200, width: 400, height: 300), on: display))
            editor.drag((50, 60), (250, 160)); editor.press(.enter)
            editor.handOff(editor.canvas.offers[0]); #expect(await idle(editor))
            #expect(targets == [.region(CGRect(x: 150, y: 260, width: 200, height: 100), on: display)])
            try await studio.close()
        }
        @Test func 复制没写完时请求关闭_写完才关_失败则留下() async throws {
            let gate = studio.slowClipboard(), editor = try await studio.open(Self.form())
            editor.copyImage(); #expect(await eventually { gate.arrivals == 1 })
            editor.requestClose(); try await Task.sleep(for: .milliseconds(30))
            #expect(!editor.isClosed && bench.clipboard.writes.isEmpty)
            gate.open()
            #expect(await eventually { editor.isClosed }); #expect(bench.clipboard.writes == [.image])
            let other = try await studio.open(Self.form())
            bench.clipboard.error = .failed(.clipboard, "被占用")
            other.copyImage(); other.requestClose()
            #expect(await eventually { other.canvas.notice?.isFailure == true }); try await Task.sleep(for: .milliseconds(20))
            #expect(!other.isClosed)
            try await studio.close()
        }
        @Test func 复制并关闭期间又画了一笔_窗口与新笔迹都在() async throws {
            let gate = studio.slowClipboard(), editor = try await masked()
            editor.copyAndClose(); #expect(await eventually { gate.arrivals == 1 })
            editor.canvas.select(Tool.pen); editor.drag((10, 200), (60, 230))
            gate.open(); #expect(await idle(editor)); try await Task.sleep(for: .milliseconds(30))
            #expect(bench.clipboard.writes == [.image] && !editor.isClosed && editor.marks.count == 2)
            try await studio.close()
        }
        /// 关了窗，途中的工作也要有人管：不等、不取消，停用时就是「释放失败」。
        @Test func 交接未完时复制并关闭_随后停用账上归零() async throws {
            let gate = Gate()
            Receiver.script.perform = { _, _ throws(ActionError) in await gate.wait(); return .empty }
            let editor = try await masked()
            editor.handOff(editor.canvas.offers[0]); #expect(await eventually { gate.arrivals == 1 })
            editor.copyAndClose()
            #expect(await eventually { editor.isClosed }); #expect(bench.clipboard.writes == [.image])
            try await studio.close()
            gate.open()
        }
        @Test func 保存面板开着时复制并关闭_留下窗口并说明_停用能收起面板() async throws {
            let editor = try await masked(), panel = Gate()
            bench.files.panel = panel
            editor.save(); editor.save()                                                        // 连按两次也只有一个面板
            #expect(await eventually { panel.arrivals == 1 })
            editor.copyAndClose()
            #expect(await eventually { editor.canvas.notice?.isFailure == true })
            #expect(!editor.isClosed && editor.canvas.notice?.text == "保存面板还开着，请先完成或取消它" && bench.clipboard.writes == [.image] && panel.arrivals == 1)
            await #expect(throws: ActionError.self) { try await editor.saveImage() }              // 停用时统一保存也不会叠出第二个
            #expect(panel.arrivals == 1)
            try await studio.close()
            panel.open()
        }

        // MARK: 停用
        /// 编码停不下来时如实报「释放失败」，但每扇窗口都已关上；编码结束后重试即归零。
        @Test func 一扇卡在编码_其余窗口照样立即关上_之后重试成功() async throws {
            let gate = studio.slowClipboard()
            let stuck = try await masked(), others = [try await masked(), try await masked()]
            stuck.copyImage(); #expect(await eventually { gate.arrivals == 1 })
            stuck.undo(); stuck.copyImage()                                                     // 前一次已被取代，但还没停下
            bench.answer(.discard)
            await #expect(throws: ActionError.failed(.release, "收尾没有结束")) { try await bench.runtime.disable(["capture.editor"]) }
            #expect(stuck.isClosed && others.allSatisfy { $0.isClosed && !$0.window.isVisible })
            gate.open()
            try await bench.runtime.release("capture.editor")
            #expect(bench.ledger.entries(of: "capture.editor").isEmpty && bench.clipboard.writes.isEmpty)
        }
        @Test func 停用前问未保存_取消则一切照旧_保存则写出合成图再关() async throws {
            let editor = try await masked()
            bench.answer(nil)
            await #expect(throws: ActionError.cancelled) { try await bench.runtime.disable(["capture.editor"]) }
            #expect(!editor.isClosed && editor.marks.count == 1 && editor.window.isVisible)
            bench.answer(.save); bench.files.error = .cancelled
            await #expect(throws: (any Error).self) { try await bench.runtime.disable(["capture.editor"]) }
            #expect(!editor.isClosed && editor.canvas.isDirty)
            bench.files.error = nil
            try await bench.runtime.disable(["capture.editor"])
            #expect(editor.isClosed && bench.files.saved.count == 1 && TestImage.pixel(bench.files.saved[0], 300, 100) == [0, 0, 0, 255])
            try await studio.close()
        }
        /// 停用时询问窗、复制、交接都还悬着，也要在宽限期内收干净，账上归零。
        @Test func 停用时工作都悬着也收得干净_可以再次启用() async throws {
            let gate = Gate()
            Receiver.script.perform = { _, _ throws(ActionError) in await gate.wait(); return .empty }
            let editor = try await masked(), other = try await studio.open(TestImage.make(width: 900, height: 500), tool: .mosaic)
            other.drag((20, 20), (200, 200)); other.copyImage()
            editor.requestClose(); #expect(await eventually { editor.window.attachedSheet != nil })
            other.handOff(try #require(other.canvas.offers.first))
            gate.open()
            try await studio.close()
            #expect(editor.isClosed && other.isClosed)
            editor.close(); await editor.finishWork()                                           // 重入无害
            try bench.runtime.enable(["capture.editor"])
            #expect(try await studio.open().canvas.title == "标注图片 1")
            try await studio.close()
        }

        /// 账本归零只说明图像放掉了；撤销记录、视图与窗口也要真的释放，不被工具栏或任务互相拉住。
        @Test func 关闭后画布_撤销记录与窗口都释放() async throws {
            weak var controller: EditorController?, canvas: Canvas?, window: NSWindow?
            try await {
                let editor = try await masked()
                editor.undo(); editor.copyImage()
                #expect(await idle(editor))
                controller = editor; canvas = editor.canvas; window = editor.window
                editor.requestClose()
                #expect(await eventually { editor.isClosed })
            }()
            #expect(await eventually { controller == nil && canvas == nil && window == nil })
            try await studio.close()
        }

        // MARK: 入口
        /// 系统会把可恢复窗口的画面存盘，里面有还没遮挡的原图。
        @Test func 窗口不参与系统的恢复存盘() async throws {
            #expect(try await !studio.open().window.isRestorable)
            try await studio.close()
        }
        /// 快捷键设置靠清单列出固定按键并查冲突，漏一个就查不出来。
        @Test func 画布里的固定按键都在清单里() {
            let keys = EditorComponent.manifest.actions.filter { $0.scope == .canvas }, combos = keys.compactMap(\.suggestedKey)
            #expect(Set(combos).count == keys.count && Set(keys.map(\.id)).count == keys.count)
            let command: [UInt16] = [8, 36, 1, 6, 29, 25, 24, 27], arrows: [UInt16] = [123, 124, 125, 126]
            let expected = command.map { KeyCombo($0, .command) } + [KeyCombo(6, [.command, .shift])] + arrows.flatMap { [KeyCombo($0), KeyCombo($0, .option)] }
                + [51, 36, 53].map { KeyCombo($0) } + Tool.allCases.map { KeyCombo($0.key.code) }
            #expect(Set(combos) == Set(expected))
            #expect(keys.filter(\.isListed).map(\.title) == ["撤销", "重做", "复制", "保存"])          // 固定按键页只列这几个，按这个次序
        }
        @Test func 截图工具栏上的标注工具都归在标注一组_其他动作不在() {
            let markup = EditorComponent.manifest.actions.filter { $0.placement.group == .markup }
            #expect(markup.filter { $0.placement.tier == .primary }.map(\.title) == ["画笔", "荧光笔", "马赛克", "遮挡"])
            #expect(Set(markup.filter { $0.placement.tier == .more }.map(\.title)) == ["直线", "箭头", "矩形", "椭圆", "文字", "编号", "裁剪"])
            #expect(markup.allSatisfy { $0.entries == [.selectionToolbar] } && EditorComponent.manifest.symbol == "pencil")
        }
        @Test func 从剪贴板_文件_贴图打开都不碰屏幕权限_截图来源停用后仍能用() async throws {
            bench.permissions.granted = []
            try await bench.clipboard.write(.image(ImageRef(copying: Self.form(), scale: 1, owner: bench.ledger.host)))
            try await bench.run("capture.editor.openClipboard")
            let file = FileRef(URL(filePath: "/tmp/旧截图.png"), grant: .ownExport)
            try await bench.run("capture.editor.open", from: .intake, input: .file(file))
            let ref = try ImageRef(copying: TestImage.make(), scale: 2, owner: bench.ledger.host)
            try await bench.run("capture.editor.open", from: .pinMenu, input: .image(ref), target: .region(CGRect(x: 1, y: 1, width: 10, height: 10), on: .init(id: 1, uuid: "屏", pixelWidth: 100, pixelHeight: 100, scale: 1)))
            ref.release()
            #expect(studio.editors.map(\.canvas.title) == ["标注图片 1", "旧截图", "标注图片 3"])
            #expect(studio.editors.map(\.canvas.fileName)[1] == "旧截图 标注")
            #expect(bench.permissions.asked.isEmpty)
            #expect(studio.editors[2].canvas.target == nil && studio.editors[2].canvas.liveOffers.isEmpty)
            for editor in studio.editors { editor.canvas.select(Tool.redact); editor.drag((20, 20), (60, 60)); #expect(editor.marks.count == 1) }
            try await studio.close()
        }
        @Test func 剪贴板没有图片_选择文件取消_都不开窗也不留图() async throws {
            await #expect(throws: ActionError.self) { try await bench.run("capture.editor.openClipboard") }
            await #expect(throws: ActionError.cancelled) { try await bench.run("capture.editor.openFile") }
            #expect(studio.editors.isEmpty && bench.ledger.entries().isEmpty)
            try await studio.close()
        }
        @Test func 每个工具都能从截图选区直接进入_选好即可画() async throws {
            for tool in (Tool.primary + Tool.more) where tool != .select {
                #expect(try await studio.open(tool: tool).canvas.tool == tool)
            }
            #expect(studio.editors.count == 11)
            try await studio.close()
        }

        // MARK: 实时采集
        @Test func 实时采集只交位置_失败留在画布_位置失效说明原因() async throws {
            var calls: [Invocation] = []
            Receiver.script.perform = { call, _ throws(ActionError) in calls.append(call); if calls.count == 2 { throw .stale }; return .empty }
            let display = ScreenTarget.Display(id: 1, uuid: "屏", pixelWidth: 3000, pixelHeight: 2000, scale: 2), target = ScreenTarget.region(CGRect(x: 100, y: 100, width: 200, height: 100), on: display)
            let editor = try await studio.open(tool: .redact, target: target)
            editor.drag((20, 20), (80, 80))
            let live = try #require(editor.canvas.liveOffers.first)
            #expect(!editor.canvas.offers.contains { $0.id == live.id })
            editor.startLive(live); #expect(await idle(editor))
            #expect(calls.count == 1 && calls[0].input == .empty && calls[0].target == target && calls[0].version == nil)
            editor.startLive(live); #expect(await idle(editor))
            #expect(editor.canvas.notice?.text == "没有完成「录屏」：原来的屏幕位置已经不在，请重新框选" && editor.marks.count == 1)
            try await studio.close()
        }
        @Test func 接收方停用后按钮随之消失() async throws {
            let editor = try await studio.open()
            #expect(editor.canvas.offers.map(\.id) == ["receiver.take", "receiver.follow"])
            try await bench.runtime.disable(["test.receiver"])
            #expect(await eventually { editor.canvas.offers.isEmpty })
            try await studio.close()
        }

        // MARK: 缩放
        @Test func 缩放与适合窗口_到上下限为止() async throws {
            let editor = try await studio.open(picture(3000, 2000), scale: 2)
            #expect(editor.canvas.zoom <= 1 && editor.scroll.isFitting)
            editor.zoom(to: 1); #expect(editor.canvas.zoom == 1 && !editor.scroll.isFitting && editor.scroll.magnification == 0.5)
            for _ in 0..<40 { editor.zoomIn() }; #expect(abs(editor.canvas.zoom - 16) < 0.01)
            for _ in 0..<80 { editor.zoomOut() }; #expect(abs(editor.canvas.zoom - 0.02) < 0.001)
            editor.fit(); #expect(editor.scroll.isFitting)
            editor.window.setContentSize(CGSize(width: 600, height: 400)); editor.window.contentView?.layoutSubtreeIfNeeded()
            #expect(editor.view.visibleRect.width >= 2999)                                      // 窗口变小仍整张可见
            try await studio.close()
        }
    }
}
