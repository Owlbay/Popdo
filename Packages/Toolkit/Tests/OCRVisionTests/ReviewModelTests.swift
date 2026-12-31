import Contracts
import CoreGraphics
import Foundation
import OCRCommon
import OCRTestSupport
@testable import OCRVision
import Testing
import ToolkitTestSupport

/// 在别的线程改来源，改完才返回。主线程这期间没空，通知只能排着。
private func advanceElsewhere(_ source: ContentSource) {
    let done = DispatchSemaphore(value: 0)
    DispatchQueue.global().async { source.advance(); done.signal() }
    done.wait()
}

@MainActor @Suite(.serialized) struct 校对 {
    // MARK: 识别与版本

    @Test func 打开就识别_认完给出各行() async throws {
        let desk = Desk(), model = try await desk.open()
        #expect(model.phase == .recognizing(done: 0, total: 0))
        #expect(await eventually { model.phase == .ready } && model.rows.map(\.text) == ["one", "two", "three"] && model.chosen.isEmpty)
        #expect(desk.engine.calls == [.init(width: 200, height: 100, region: nil)])
    }
    /// 刚遮住的内容不能还留在另一扇窗口里等人点过去。
    @Test func 只改来源_不碰窗口_旧图旧字当场放掉() async throws {
        let desk = Desk(offers: [FakeHandoff.translate]), source = ContentSource(), model = try await desk.review(version: source.current)
        #expect(model.canSend && desk.held.contains { $0.hasPrefix("图像") })
        source.advance()
        #expect(model.phase == .changed && model.picture == nil && model.rows.isEmpty && !model.canSend)
        #expect(!desk.held.contains { $0.hasPrefix("图像") })
        #expect(model.strip == .init(lead: .warning, text: "图片改过了"))
        model.copy(); model.translate(); model.recognize(); model.toggleRegion()
        await Task.yield()
        #expect(desk.clipboard.texts.isEmpty && desk.handoff.calls.isEmpty && desk.engine.calls.count == 1 && !model.isCropping)
    }
    /// 在别的线程改时，通知要排到主线程，这时按下复制也不能带出旧字。
    @Test func 别的线程改了来源_通知没到就复制_也会先发现() async throws {
        let desk = Desk(), source = ContentSource(), model = try await desk.review(version: source.current)
        advanceElsewhere(source)
        #expect(model.phase == .ready)
        model.copy()
        #expect(model.phase == .changed)
        for _ in 0..<20 { await Task.yield() }
        #expect(desk.clipboard.texts.isEmpty)
    }
    @Test func 图片改过后换服务_仍写着改过了() async throws {
        let cloud = FakeOcrEngine.external(), desk = Desk(source: FakeEngineSource([cloud])), source = ContentSource(), model = try await desk.review(version: source.current)
        source.advance()
        model.choose(cloud.info.id)
        #expect(model.phase == .changed && model.strip == .init(lead: .warning, text: "图片改过了"))
    }
    @Test func 改动后迟到的结果不显示() async throws {
        let desk = Desk(), gate = Gate(), source = ContentSource()
        desk.engine.gate = gate
        let model = try await desk.open(version: source.current)
        #expect(await eventually { gate.arrivals == 1 })
        source.advance()
        gate.open()
        #expect(await eventually { desk.engine.finished == 1 && model.phase == .changed } && model.rows.isEmpty)
    }
    @Test func 来源只是关了照常可用() async throws {
        let desk = Desk(), source = ContentSource(), model = try await desk.review(version: source.current)
        source.close()
        model.copy()
        #expect(await eventually { desk.clipboard.texts == ["one\ntwo\nthree"] } && model.phase == .ready)
    }
    @Test func 改过再关的来源也算改过() async throws {
        let desk = Desk(), source = ContentSource(), model = try await desk.review(version: source.current)
        source.advance(); source.close()
        #expect(model.phase == .changed && model.picture == nil && model.rows.isEmpty)
        model.copy()
        for _ in 0..<20 { await Task.yield() }
        #expect(desk.clipboard.texts.isEmpty)
    }
    @Test func 换范围之后_旧范围迟到的结果不显示() async throws {
        let desk = Desk(), gate = Gate(), next = Gate()
        desk.engine.gate = gate
        let model = try await desk.open()
        #expect(await eventually { gate.arrivals == 1 })
        desk.engine.gate = next
        desk.engine.result = .success(.of(["new"]))
        model.crop(to: CGRect(x: 10, y: 10, width: 50, height: 40))
        #expect(model.rows.isEmpty && model.region == CGRect(x: 10, y: 10, width: 50, height: 40))
        gate.open()
        // 旧的那次已经收场，新的还在认：旧的不能把状态也盖掉。
        #expect(await eventually { desk.engine.finished == 1 && next.arrivals == 1 } && model.phase == .recognizing(done: 0, total: 0) && model.rows.isEmpty)
        next.open()
        #expect(await eventually { model.phase == .ready } && model.rows.map(\.text) == ["new"])
        #expect(desk.engine.calls.last?.region == CGRect(x: 10, y: 10, width: 50, height: 40))
    }
    @Test func 缩小范围按钮_有范围时回到整张_手滑的不算() async throws {
        let desk = Desk(), model = try await desk.review()
        model.toggleRegion()
        #expect(model.isCropping)
        model.crop(to: CGRect(x: 10, y: 10, width: 3, height: 40))
        #expect(!model.isCropping && model.region == nil && desk.engine.calls.count == 1)
        model.crop(to: CGRect(x: -20, y: 10, width: 100, height: 400))
        #expect(model.region == CGRect(x: 0, y: 10, width: 80, height: 90))
        model.toggleRegion()
        #expect(model.region == nil && !model.isCropping && model.phase == .recognizing(done: 0, total: 0))
    }
    @Test func 停止后没有迟到写入() async throws {
        let desk = Desk(), gate = Gate()
        desk.engine.gate = gate
        let model = try await desk.open()
        #expect(await eventually { gate.arrivals == 1 })
        model.stop()
        #expect(model.phase == .stopped && model.strip == nil)
        gate.open()
        #expect(await eventually { desk.engine.finished == 1 })
        for _ in 0..<20 { await Task.yield() }
        #expect(model.phase == .stopped && model.rows.isEmpty && desk.clipboard.texts.isEmpty)
        model.copy()
        await Task.yield()
        #expect(desk.clipboard.texts.isEmpty)
        desk.engine.gate = nil
        model.recognize()
        #expect(await eventually { model.phase == .ready })
    }
    @Test func 失败后可以重试_也可以不管() async throws {
        let desk = Desk()
        desk.engine.result = .failure(.failed)
        let model = try await desk.open()
        #expect(await eventually { model.phase == .failed(.failed) })
        #expect(model.strip == .init(lead: .failure, text: "识别失败", acts: [.retry, .dismiss]))
        model.act(.dismiss)
        #expect(model.phase == .stopped)
        desk.engine.result = .success(.of(["ok"]))
        model.act(.retry)
        #expect(await eventually { model.phase == .ready })
    }
    @Test func 长图三块以上才写段数_并报进行中的工作() async throws {
        let desk = Desk(), gate = Gate()
        desk.engine.gate = gate
        desk.engine.steps = [(0, 8), (3, 8), (2, 8)]
        let model = try await desk.open()
        #expect(await eventually { model.phase == .recognizing(done: 3, total: 8) })
        #expect(model.strip == .init(lead: .progress(3.0 / 8), text: "3 / 8", acts: [.cancel]))
        let activity = try #require(desk.stand?.activities.first)
        #expect(activity.title == "OCR" && activity.detail == "3 / 8 段" && activity.state == .running && activity.control == OcrID.stop && activity.fraction == 0.375)
        gate.open()
        #expect(await eventually { model.phase == .ready } && desk.stand?.activities.isEmpty == true)
    }
    @Test func 按正在运行页的取消_这一行里的都停_没列出来的不受影响() async throws {
        let desk = Desk(), gate = Gate()
        desk.engine.gate = gate
        desk.engine.steps = [(2, 5)]
        let first = try await desk.open()
        #expect(await eventually { gate.arrivals == 1 })
        desk.engine.steps = [(1, 3)]
        let second = try await desk.open()
        #expect(await eventually { gate.arrivals == 2 })
        desk.engine.steps = [(1, 2)]
        let short = try await desk.open()
        #expect(await eventually { short.phase == .recognizing(done: 1, total: 2) && desk.stand?.activities.map(\.detail) == ["3 / 8 段"] })
        try await desk.bench.run(OcrID.stop, from: .settings)
        #expect(await eventually { first.phase == .stopped && second.phase == .stopped } && desk.stand?.activities.isEmpty == true)
        #expect(short.phase == .recognizing(done: 1, total: 2) && first.strip == nil && desk.bench.ledger.entries(of: "ocr.text").count { $0.bytes == 0 } == 1)
        gate.open()
        #expect(await eventually { short.phase == .ready && !desk.bench.ledger.entries(of: "ocr.text").contains { $0.bytes == 0 } })
    }
    @Test func 两块以内只写识别中_不报工作() async throws {
        let desk = Desk(), gate = Gate()
        desk.engine.gate = gate
        desk.engine.steps = [(1, 2)]
        let model = try await desk.open()
        #expect(await eventually { model.phase == .recognizing(done: 1, total: 2) })
        #expect(model.strip == .init(lead: .busy, text: "识别中", acts: [.cancel]) && desk.stand?.activities.isEmpty == true)
        gate.open()
    }

    // MARK: 校对与复制

    @Test func 没勾选复制全部_勾了只复制勾选的_改过的字算数() async throws {
        let desk = Desk(), model = try await desk.review()
        model.copy()
        #expect(await eventually { desk.clipboard.texts == ["one\ntwo\nthree"] && model.isCopied })
        model.toggle(2); model.toggle(0); model.setText("改过", of: 2)
        #expect(model.isAllOn == nil)
        model.copy()
        #expect(await eventually { desk.clipboard.texts.last == "one\n改过" })
        model.setAll(true)
        #expect(model.isAllOn == true && model.chosen.count == 3)
    }
    @Test func 零行不写剪贴板() async throws {
        let desk = Desk(.of([])), model = try await desk.review()
        #expect(!model.canSend && model.strip == nil)
        model.copy()
        for _ in 0..<20 { await Task.yield() }
        #expect(desk.clipboard.texts.isEmpty && desk.clipboard.others.isEmpty)
    }
    @Test func 复制没成功时写出原因_剪贴板没有变() async throws {
        let desk = Desk(), model = try await desk.review()
        desk.clipboard.error = .failed(.clipboard, "写不进剪贴板")
        model.copy()
        #expect(await eventually { model.strip == .init(lead: .failure, text: "写不进剪贴板", acts: [.dismiss]) } && !model.isCopied && desk.clipboard.texts.isEmpty)
        desk.clipboard.error = nil
        model.copy()
        #expect(await eventually { model.isCopied } && model.strip == nil)
    }
    @Test func 窗口里改复制方式不改偏好() async throws {
        let desk = Desk()
        try desk.fakes.vault.preferences("ocr.text", version: 1).save(OcrPreferences())
        let model = try await desk.review()
        #expect(model.style == .keepLines)
        model.style = .mergeParagraphs
        model.copy()
        #expect(await eventually { desk.clipboard.texts == ["one two three"] })
        #expect(OcrPreferences.load(from: desk.fakes.vault.preferences("ocr.text", version: 1)).copyStyle == .keepLines)
    }
    @Test func 每次开窗都重新读偏好() async throws {
        let desk = Desk()
        try await desk.review()
        var chosen = OcrPreferences()
        chosen.copyStyle = .mergeParagraphs
        try desk.fakes.vault.preferences("ocr.text", version: 1).save(chosen)
        let model = try await desk.review()
        #expect(model.style == .mergeParagraphs)
    }
    @Test func 没有评分的行不显示警告_也不给假评分() async throws {
        let desk = Desk(.of(["a", "b"], confidence: nil), offers: [FakeHandoff.translate]), model = try await desk.review()
        #expect(model.rows.allSatisfy { $0.confidence == nil && !$0.isDoubtful })
        model.translate()
        #expect(await eventually { desk.handoff.calls.first?.lines.map(\.confidence) == [nil, nil] })
    }
    @Test func 只标低于门槛的那一档() async throws {
        var some = Recognition.of(["低", "中", "高"])
        some.lines[0].confidence = 0.3; some.lines[1].confidence = 0.5
        let model = try await Desk(some).review()
        #expect(model.rows.map(\.isDoubtful) == [true, false, false])
    }
    @Test func 多栏与接缝各有提醒_看过就收起() async throws {
        let columns = try await Desk(.of(["a"], order: .uncertain(.columns))).review()
        #expect(columns.strip == .init(lead: .warning, text: "多栏，顺序可能不对", acts: [.narrow, .dismiss]))
        columns.act(.narrow)
        #expect(columns.isCropping)
        columns.act(.dismiss)
        #expect(columns.strip == nil && columns.canSend)
        let seam = try await Desk(.of(["a"], order: .uncertain(.seam))).review()
        #expect(seam.strip == .init(lead: .warning, text: "有几行可能断开了", acts: [.dismiss]))
    }

    // MARK: 翻译

    @Test func 没有翻译时不显示翻译按钮() async throws {
        let desk = Desk(offers: [FakeHandoff.pin]), model = try await desk.review()
        #expect(model.translation == nil)
        model.translate()
        #expect(desk.handoff.calls.isEmpty)
        desk.handoff.offers = [FakeHandoff.pin, FakeHandoff.translate]
        #expect(model.translation?.id == "translate.text")
        desk.handoff.offers = []
        #expect(model.translation == nil)
    }
    @Test func 交给翻译的是校对后的所选行_跟着图的版本() async throws {
        let source = ContentSource(), desk = Desk(offers: [FakeHandoff.pin, FakeHandoff.translate]), model = try await desk.review(version: source.current)
        model.toggle(1); model.setText("二", of: 1)
        model.translate()
        #expect(await eventually { desk.handoff.calls.count == 1 })
        let call = desk.handoff.calls[0]
        #expect(call.action == "translate.text" && call.entry == .resultPanel && call.lines == [TextLine("二", confidence: 1, frame: CGRect(x: 10, y: 30, width: 100, height: 14))])
        #expect(call.version == source.current)
        // 改字、改勾选不作废已经打开的译文。
        model.setText("贰", of: 1); model.toggle(0)
        #expect(call.version?.isCurrent == true)
        source.advance()
        #expect(call.version?.isOutdated == true && model.phase == .changed)
    }
    @Test func 翻译没接下时写出原因_自己取消的不写() async throws {
        let desk = Desk(offers: [FakeHandoff.translate]), model = try await desk.review()
        desk.handoff.error = .cancelled
        model.translate()
        #expect(await eventually { desk.handoff.calls.count == 1 })
        for _ in 0..<20 { await Task.yield() }
        #expect(model.strip == nil)
        desk.handoff.error = .needsSetup("还没设置翻译服务")
        model.translate()
        #expect(await eventually { model.strip?.text == "还没设置翻译服务" } && model.canSend)
    }

    // MARK: 外接引擎

    @Test func 要确认的引擎先停在还没发送_点了才识别() async throws {
        let cloud = FakeOcrEngine.external(), source = FakeEngineSource([cloud]), desk = Desk(source: source), model = try await desk.review()
        cloud.result = .success(.of(["plain"], confidence: nil, order: .unknown, hasFrames: false))
        model.toggle(0)
        model.choose(cloud.info.id)
        #expect(model.phase == .unsent && model.rows.isEmpty && cloud.calls.isEmpty)
        #expect(model.strip == .init(lead: .none, text: "还没发送", acts: [.send]))
        let gate = Gate()
        cloud.gate = gate
        model.act(.send)
        #expect(model.strip == .init(lead: .busy, text: "视觉模型", acts: [.stop]))
        gate.open()
        #expect(await eventually { model.phase == .ready } && model.plainText == "plain" && cloud.calls.count == 1 && model.strip == nil)
        model.plainText = "改\n两行"
        model.copy()
        #expect(await eventually { desk.clipboard.texts == ["改\n两行"] })
        #expect(model.rows.allSatisfy { $0.confidence == nil && $0.frame == nil })
    }
    /// 去校对窗口时，没改到的行照样标得出位置与评分。
    @Test(arguments: [("a\nB\nc", [0, 1, 2]), ("a\nc", [0, 2]), ("a\nb\nb2\nc", [0, 1, nil, 2]), ("a\nb\nc\nd", [0, 1, 2, nil]), ("x\na\nb\nc", [nil, 0, 1, 2]), ("ab\nc", [0, 2]), ("", [0])])
    func 整块改字_没改到的行留着评分与位置(_ text: String, _ from: [Int?]) async throws {
        let desk = Desk(.of(["a", "b", "c"])), model = try await desk.review(), old = model.rows
        model.plainText = text
        #expect(model.plainText == text && model.rows.map(\.frame) == from.map { $0.flatMap { old[$0].frame } } && model.rows.map(\.confidence) == from.map { $0.flatMap { old[$0].confidence } })
        #expect(Set(model.rows.map(\.id)).count == from.count && !model.needsReview)
    }
    @Test func 整块改字_带换行的一行不拆() async throws {
        let desk = Desk(.of(["a", "码\n第二行", "c"])), model = try await desk.review()
        model.plainText = "a!\n码\n第二行\nc"
        #expect(model.rows.map(\.text) == ["a!", "码\n第二行", "c"])
        model.plainText = "a!\n码\n改了\nc"
        #expect(model.rows.map(\.text) == ["a!", "码\n改了", "c"])
    }
    @Test func 在确认框里取消就回到还没发送() async throws {
        let cloud = FakeOcrEngine.external(), desk = Desk(source: FakeEngineSource([cloud], preferred: OcrEngineID("ext.视觉模型"))), model = try await desk.open()
        #expect(model.phase == .unsent && desk.engine.calls.isEmpty)
        cloud.result = .failure(.cancelled)
        model.act(.send)
        #expect(await eventually { cloud.finished == 1 && model.phase == .unsent })
    }
    @Test func 超限给两个按钮_改用系统识别() async throws {
        let cloud = FakeOcrEngine.external(), desk = Desk(source: FakeEngineSource([cloud])), model = try await desk.review()
        cloud.result = .failure(.tooLarge(bytes: 12 << 20, limit: 10 << 20))
        model.choose(cloud.info.id)
        model.act(.send)
        #expect(await eventually { model.strip == .init(lead: .failure, text: "12 MB，服务上限 10 MB", acts: [.narrow, .useSystem]) })
        model.act(.useSystem)
        #expect(await eventually { model.phase == .ready } && model.engine.info.id == .system)
    }
    @Test func 没认完的写明_纯文本也一样() async throws {
        let cloud = FakeOcrEngine.external(), desk = Desk(source: FakeEngineSource([cloud], preferred: cloud.info.id)), model = try await desk.open()
        cloud.result = .success(.of(["前半"], confidence: nil, order: .uncertain(.cut), hasFrames: false))
        model.act(.send)
        #expect(await eventually { model.strip == .init(lead: .warning, text: "没有认完，后面还有文字", acts: [.narrow, .dismiss]) } && model.canSend)
        model.act(.dismiss)
        #expect(model.strip == nil && model.plainText == "前半")
    }
    @Test func 首选服务用不了就说明_不自动换成系统() async throws {
        let desk = Desk(source: FakeEngineSource([], preferred: OcrEngineID("ext.gone"))), model = try await desk.open()
        for _ in 0..<20 { await Task.yield() }
        #expect(model.phase == .failed(.unavailable("")) && desk.engine.calls.isEmpty && model.strip == .init(lead: .failure, text: "OCR 服务用不了"))
        model.choose(.system)
        #expect(await eventually { model.phase == .ready })
    }
    @Test func 首选服务用不了时_换范围和换图都只记下_选定服务才识别() async throws {
        let source = ContentSource(), desk = Desk(source: FakeEngineSource([], preferred: OcrEngineID("ext.gone"))), model = try await desk.open(version: source.current)
        model.toggleRegion()
        model.crop(to: CGRect(x: 10, y: 10, width: 50, height: 40))
        for _ in 0..<20 { await Task.yield() }
        #expect(model.phase == .failed(.unavailable("")) && model.region == CGRect(x: 10, y: 10, width: 50, height: 40) && desk.engine.calls.isEmpty)
        source.advance()
        try await desk.open(version: source.current)
        for _ in 0..<20 { await Task.yield() }
        #expect(model.phase == .failed(.unavailable("")) && model.region == nil && desk.engine.calls.isEmpty)
        model.crop(to: CGRect(x: 20, y: 10, width: 50, height: 40))
        model.choose(.system)
        #expect(await eventually { model.phase == .ready } && desk.engine.calls == [.init(width: 200, height: 100, region: CGRect(x: 20, y: 10, width: 50, height: 40))])
    }

    // MARK: 收场

    @Test func 关窗后账上为零() async throws {
        let desk = Desk(offers: [FakeHandoff.translate]), gate = Gate()
        try await desk.review()
        desk.engine.gate = gate
        try await desk.open()
        #expect(await eventually { gate.arrivals == 1 } && !desk.held.isEmpty)
        desk.windows.forEach { $0.pressClose() }
        #expect(await eventually { desk.held.isEmpty } && desk.stand?.real.windows.isEmpty == true)
        #expect(desk.clipboard.texts.isEmpty)
        gate.open()
    }
    @Test func 停用时全部停下_账上为零_复制不会迟到() async throws {
        let desk = Desk(offers: [FakeHandoff.translate]), model = try await desk.review(), gate = Gate(), hand = Gate()
        desk.clipboard.gate = gate; desk.handoff.gate = hand
        model.copy(); model.translate()
        #expect(await eventually { gate.arrivals == 1 && hand.arrivals == 1 })
        let windows = desk.windows
        async let off: Void = desk.bench.runtime.disable(["ocr.text"])
        #expect(await eventually { windows.allSatisfy(\.isClosed) })
        gate.open()
        try await off
        #expect(desk.held.isEmpty && desk.clipboard.texts.isEmpty && desk.bench.failures.isEmpty)
    }
}
