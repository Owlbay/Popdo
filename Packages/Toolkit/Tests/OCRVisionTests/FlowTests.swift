import Contracts
import CoreGraphics
import Foundation
import OCRCommon
import OCRTestSupport
@testable import OCRVision
import Testing
import ToolkitTestSupport

@MainActor @Suite(.serialized) struct 流程 {
    // MARK: 截图 OCR

    @Test func 按Esc_断屏都不留东西() async throws {
        for leave in [{ (selection: FakeSelection) in selection.pressEscape() }, { $0.loseDisplay() }] {
            let desk = Desk(), selection = try #require(desk.selection)
            let task = try desk.bench.router.start(Invocation(action: OcrID.region, source: .menu))
            #expect(await eventually { selection.isOpen })
            await Task.yield()
            leave(selection)
            await #expect(throws: ActionError.self) { try await task.value.get() }
            #expect(!selection.isOpen && desk.windows.isEmpty && desk.held.isEmpty && desk.clipboard.texts.isEmpty)
        }
    }
    @Test func 框选时停用_选区收起_账上为零() async throws {
        let desk = Desk(), selection = try #require(desk.selection)
        let task = try desk.bench.router.start(Invocation(action: OcrID.region, source: .menu))
        #expect(await eventually { selection.isOpen })
        try await desk.bench.runtime.disable(["ocr.text"])
        _ = await task.value
        #expect(!selection.isOpen && desk.held.isEmpty)
    }

    // MARK: 剪贴板图片

    @Test func 没有选区服务时仍能识别剪贴板图片() async throws {
        let desk = Desk(hasSelection: false)
        #expect(desk.bench.router.availability(of: OcrID.region, kind: .empty, from: .menu) != nil)
        desk.clipboard.image = TestImage.make()
        desk.bench.permissions.granted = []   // 拒绝录屏也照样可用（OCR-01）
        try await desk.bench.run(OcrID.clipboard)
        #expect(await eventually { desk.model.phase == .ready } && desk.model.origin == .clipboard && desk.bench.permissions.asked.isEmpty)
        desk.model.setText("离线改过", of: 0)
        desk.model.toggle(0)
        desk.model.copy()
        #expect(await eventually { desk.clipboard.texts == ["离线改过"] })
    }
    @Test func 剪贴板里没有图片_给一条提示_可以改选文件() async throws {
        let desk = Desk()
        try await desk.bench.run(OcrID.clipboard)
        let notice = try #require(desk.fakes.notices.visible.first)
        #expect(notice.title == "剪贴板里没有图片" && notice.button == "选文件…" && desk.windows.isEmpty && desk.bench.failures.isEmpty)
        #expect(notice.isOneLine && !notice.showsIcon)
        // 没有选中文件，替身当作取消：安静结束。
        desk.fakes.notices.press("选文件…")
        #expect(await eventually { desk.fakes.notices.visible.isEmpty })
        for _ in 0..<20 { await Task.yield() }
        #expect(desk.windows.isEmpty && desk.fakes.notices.shown.count == 1 && desk.held.isEmpty)
    }

    @Test func 从提示上选了文件_开窗识别_文件名写在标题旁边() async throws {
        let desk = Desk()
        desk.bench.files.picked = URL(filePath: "/dev/null/收据.png")
        try await desk.bench.run(OcrID.clipboard)
        desk.fakes.notices.press("选文件…")
        #expect(await eventually { desk.windows.count == 1 } && desk.model.origin == .file("收据.png") && desk.fakes.notices.visible.isEmpty)
        #expect(await eventually { desk.model.phase == .ready })
        let controller = ReviewController(desk.model, cascade: 0) {}
        controller.announce = { _ in }
        #expect(controller.window.title == "OCR 收据.png")
    }

    // MARK: 别处交来的

    @Test func 收图_收文件_收识别行_来源写在标题旁边() async throws {
        let desk = Desk()
        for (entry, origin) in [(EntryID.selectionToolbar, OcrOrigin.screenshot), (.editorToolbar, .editor), (.pinMenu, .pin), (.intake, .other)] {
            #expect(try await desk.open(from: entry).origin == origin)
        }
        try await desk.bench.run(OcrID.recognize, from: .intake, input: .file(FileRef(URL(filePath: "/dev/null/报错.png"), grant: .drop)))
        #expect(desk.model.origin == .file("报错.png"))
        #expect(await eventually { desk.model.phase == .ready })
        let calls = desk.engine.calls.count
        _ = try await desk.stand!.perform(Invocation(action: OcrID.review, source: .resultPanel, input: .lines([TextLine("别人的", confidence: 0.3), TextLine("第二行")])))
        #expect(!desk.model.hasPicture && desk.model.phase == .ready && desk.model.rows.map(\.isDoubtful) == [true, false] && desk.model.strip == nil)
        desk.model.copy()
        #expect(await eventually { desk.clipboard.texts == ["别人的\n第二行"] } && desk.engine.calls.count == calls)
    }
    @Test func 系统服务交来图片与文件_照样开窗识别_别的动作进不来() async throws {
        let desk = Desk(), image = try desk.image()
        try await desk.bench.run(OcrID.recognize, from: .service, input: .file(FileRef(URL(filePath: "/dev/null/报错.png"), grant: .service)))
        #expect(desk.model.origin == .file("报错.png"))
        try await desk.bench.run(OcrID.recognize, from: .service, input: .image(image))
        image.release()
        #expect(desk.model.origin == .other && desk.windows.count == 2)
        for action in OcrComponent.manifest.actions {
            let kinds = Content.Kind.allCases.filter { desk.bench.router.availability(of: action.id, kind: $0, from: .service) == nil }
            #expect(Set(kinds) == (action.id == OcrID.recognize ? [.image, .file] : []), "\(action.id)")
        }
    }
    @Test func 同一个来源再交来_用原来那扇窗_没改过就不重认() async throws {
        let desk = Desk(), source = ContentSource(), model = try await desk.review(version: source.current)
        model.setText("改过", of: 0)
        try await desk.open(version: source.current)
        #expect(desk.windows.count == 1 && desk.windows[0].shows == 2 && model.rows[0].text == "改过" && desk.engine.calls.count == 1)
        source.advance()
        try await desk.open(version: source.current)
        #expect(desk.windows.count == 1 && model.rows.isEmpty)
        #expect(await eventually { model.phase == .ready } && model.rows[0].text == "one" && desk.engine.calls.count == 2)
        #expect(desk.held.count { $0.hasPrefix("图像") } == 1)
        try await desk.open(version: ContentSource().current)
        #expect(desk.windows.count == 2 && desk.windows[1].cascade == 1)
    }
    @Test func 图片改过之后_同一个来源再交来就认新图() async throws {
        let desk = Desk(), source = ContentSource(), model = try await desk.review(version: source.current)
        source.advance()
        #expect(model.phase == .changed && model.picture == nil)
        desk.engine.result = .success(.of(["new"]))
        try await desk.open(version: source.current)
        #expect(await eventually { model.phase == .ready } && model.rows.map(\.text) == ["new"] && desk.windows.count == 1 && desk.engine.calls.count == 2)
        model.copy()
        #expect(await eventually { desk.clipboard.texts == ["new"] })
    }
    @Test func 不带界面的识别_只用系统引擎_给出行评分与位置() async throws {
        let cloud = FakeOcrEngine.external(), desk = Desk(source: FakeEngineSource([cloud], preferred: OcrEngineID("ext.视觉模型")))
        try await desk.open()   // 首选是外接的，停在还没发送
        let image = try desk.image()
        let owned = try image.transferred(to: desk.bench.ledger.host)
        let content = try await desk.stand!.perform(Invocation(action: OcrID.lines, source: .pipeline, input: .image(owned)))
        guard case .lines(let lines) = content else { Issue.record("没有给出行"); return }
        #expect(lines.map(\.text) == ["one", "two", "three"] && lines[1].confidence == 1 && lines[1].frame == CGRect(x: 10, y: 30, width: 100, height: 14))
        #expect(cloud.calls.isEmpty && desk.engine.calls.count == 1 && desk.windows.count == 1)
        #expect(throws: ActionError.stale) { try owned.cgImage() }
        image.release()
    }

    @Test func 交给翻译的行里没有二维码() async throws {
        let desk = Desk()
        try await desk.open()
        var found = Recognition.of(["Scan me"]); found.lines.append(OcrLine(id: 1, "https://example.com", confidence: 1, isCode: true))
        desk.engine.result = .success(found)
        let image = try desk.image(), content = try await desk.stand!.perform(Invocation(action: OcrID.lines, source: .pipeline, input: .image(try image.transferred(to: desk.bench.ledger.host))))
        guard case .lines(let lines) = content else { Issue.record("没有给出行"); return }
        #expect(lines.map(\.text) == ["Scan me"])
        image.release()
    }

    // MARK: 给框选取字

    @Test func 取字拿到只用本机的识别与校对入口() async throws {
        let cloud = FakeOcrEngine.external(), desk = Desk(source: FakeEngineSource([cloud], preferred: OcrEngineID("ext.视觉模型"))), quick = FakeQuick()
        desk.bench.capabilities.register(.ocrQuickCopy) { _ in quick }
        try await desk.open()
        quick.body = { [bench = desk.bench] ocr throws(ActionError) in
            let image = try ImageRef(copying: TestImage.make(), scale: 1, owner: bench.ledger.host), found = try await ocr.recognizeOnDevice(image) { _, _ in }
            #expect(isTrusted(found) && cloud.calls.isEmpty)
            try ocr.openReview(image, origin: .screenshot, result: found)
        }
        _ = try await desk.stand!.perform(Invocation(action: OcrID.quickCopy, source: .menu))
        // 带着结果开窗，不再认一遍。
        #expect(desk.windows.count == 2 && desk.model.phase == .ready && desk.engine.calls.count == 1 && desk.model.rows.count == 3)
    }
    @Test func 清单与设计一致() {
        let manifest = OcrComponent.manifest
        #expect(manifest.id == "ocr.text" && manifest.enabledByDefault && manifest.provides == ["ocr.text"] && manifest.background == nil && manifest.storedData.isEmpty)
        #expect(manifest.actions.filter { $0.entries.contains(.menu) }.sorted { $0.placement.order < $1.placement.order }.map(\.title) == ["截图 OCR", "框选取字并复制", "框选公式转 LaTeX", "识别剪贴板图片"])
        #expect(manifest.actions.filter { $0.entries.contains(.search) }.map(\.id) == [OcrID.region, OcrID.quickCopy, OcrID.formula, OcrID.clipboard])
        #expect(manifest.actions.filter { !$0.permissions.isEmpty }.map(\.id) == [OcrID.region, OcrID.quickCopy, OcrID.formula])
        let collect = manifest.actions.first { $0.id == OcrID.recognize }
        #expect(collect?.effects.isEmpty == true && collect?.requires.isEmpty == true && collect?.followsSource == true)
    }
}
@MainActor private final class FakeQuick: QuickCopying {
    var body: @MainActor (any OcrDesk) async throws(ActionError) -> Void = { _ in }
    func run(_ call: Invocation, desk: any OcrDesk) async throws(ActionError) -> Content { try await body(desk); return .empty }
    func reveal() {}
    func stop() async {}
}
