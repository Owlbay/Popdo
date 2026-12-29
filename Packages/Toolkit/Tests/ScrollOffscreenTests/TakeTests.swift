import Contracts
import CoreGraphics
import Foundation
import ImageIO
import Testing
import ToolkitTestSupport
@testable import WorkBudget
@testable import CaptureScroll

/// 从帧到成图走一遍，像素逐个比对。
@MainActor private final class Desk {
    let ledger = Ledger(), pressure = FakePressure(), folders = FakeDataFolder(), owner: Owner, center: WorkCenter, job: any WorkJob, take: ScrollTake, root: URL
    /// 设了就在写每个分块前等它。
    init(chunkRows: Int? = 256, maxHeight: Int = ScrollLimits.maxHeight, gate: Gate? = nil, horizontal: Bool = false) throws {
        owner = Owner(component: "capture.scroll", ledger: ledger)
        center = WorkCenter(pressure: pressure)
        let work = center.service(for: owner)
        job = try work.begin("长截图", .longCapture)
        root = try folders.service(for: owner).url(.cache)
        take = try ScrollTake(format: PageFormat(width: Page.width, scale: 1, horizontal: horizontal), root: root, owner: owner, workload: work, job: job, maxHeight: maxHeight, chunkRows: chunkRows) {
            await gate?.wait()
            try await ChunkStore.png($0, $1)
        }
    }
    var files: [String] { (FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil)?.allObjects as? [URL] ?? []).map(\.lastPathComponent).filter { $0.hasSuffix(".png") }.sorted() }
    /// 正在内存里的分块：几块、共多少字节。
    var load: (items: Int, bytes: Int) { let held = ledger.entries().filter { $0.label == "处理中的内容" }; return (held.count, held.reduce(0) { $0 + $1.bytes }) }
    func pixels(_ picture: LongPicture) throws -> Page.Rows {
        let image = try picture.image(0..<picture.height, for: owner)
        defer { image.release() }
        return Page.read(try image.cgImage())
    }
    /// 全部收掉，核对账上归零、临时文件删光。
    func close(_ picture: LongPicture? = nil) async {
        picture?.release()
        await take.discard()
        job.finish()
        #expect(await eventually { self.ledger.entries().isEmpty })
        #expect((try? FileManager.default.contentsOfDirectory(atPath: root.path))?.isEmpty == true)
    }
}

@MainActor @Suite struct 长图拼接与分块 {
    private let page = Page(content: Page.numbered(), header: Page.lines(["构建 318"], background: 0xFFE6_E6E6), footer: Page.lines(["状态栏"], background: 0xFFCC_CCCC))
    private static let failure = ActionError.failed(.diskFull, "磁盘空间不足")

    @Test func 横向保留左右固定栏_复制与分段保存不翻转() async throws {
        func transpose(_ rows: Page.Rows) -> Page.Rows {
            rows[0].indices.map { x in rows.map { $0[x] } }
        }
        let desk = try Desk(horizontal: true)
        for offset in [0, 127, 315] {
            let frame = Page.frame(transpose(page.rows(at: offset)))
            #expect(try await desk.take.accept(frame) == .grew)
        }
        let picture = try await desk.take.finish()
        let whole = page.whole(to: 315)
        #expect(try desk.pixels(picture) == transpose(whole))
        let file = desk.root.appending(path: "part.png")
        try LongPNG.write(picture, 120..<827, to: file)
        let source = try #require(CGImageSourceCreateWithURL(file as CFURL, nil))
        let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        #expect(Page.read(image) == transpose(Array(whole[120..<827])))
        try FileManager.default.removeItem(at: file)
        await desk.close(picture)
    }

    /// A10：固定页头下 001–200 行各出现一次。
    @Test(arguments: [true, false]) func 滚完200行_与原页面逐像素相等(_ hasBars: Bool) async throws {
        let desk = try Desk(), page = hasBars ? page : Page(content: page.content)
        var scroll = 0, steps = [37, 260, 1, 399, 113, 24, 350]
        #expect(try await desk.take.accept(page.frame(at: 0)) == .grew)
        while scroll < page.end {
            scroll = min(page.end, scroll + steps[0]); steps.append(steps.removeFirst())
            #expect(try await desk.take.accept(page.frame(at: scroll)) == .grew)
        }
        #expect(try await desk.take.accept(page.frame(at: scroll)) == .unchanged)
        let picture = try await desk.take.finish()
        #expect(picture.height == page.header.count + page.content.count + page.footer.count && picture.parts.count == 1)
        #expect(try desk.pixels(picture) == page.whole(to: page.end))
        #expect(desk.load.items == 0 && desk.files.count > picture.height / 256)
        await desk.close(picture)
    }
    @Test func 底栏取末帧的_顶栏取首帧的() async throws {
        let desk = try Desk()
        var last = page
        last.header = Page.lines(["构建 319"], background: 0xFFE6_E6E6); last.footer = Page.lines(["已到末尾"], background: 0xFFCC_CCCC)
        for frame in [page.frame(at: 0), page.frame(at: 200), last.frame(at: 400)] { #expect(try await desk.take.accept(frame) == .grew) }
        let picture = try await desk.take.finish()
        #expect(try desk.pixels(picture) == page.header + page.content[0..<400 + page.band] + last.footer)
        await desk.close(picture)
    }
    @Test func 跳页暂停_撤回末段再滚能接上_逐像素相等() async throws {
        let desk = try Desk()
        for scroll in [0, 300, 700] { #expect(try await desk.take.accept(page.frame(at: scroll)) == .grew) }
        #expect(try await desk.take.accept(page.frame(at: 2400)) == .lost)
        let before = await desk.take.progress
        #expect(before.height == page.viewport + 700 && before.seams.count == 2)
        #expect(await desk.take.undo())
        let after = await desk.take.progress
        #expect(after.height == page.viewport + 300 && after.seams.count == 1)
        for scroll in [500, 900, 1300] { #expect(try await desk.take.accept(page.frame(at: scroll)) == .grew) }
        let picture = try await desk.take.finish()
        #expect(try desk.pixels(picture) == page.whole(to: 1300))
        await desk.close(picture)
    }
    /// 首帧跨了几个分块，底栏那几行曾被去掉，撤回后要原样回来。
    @Test func 撤回到只剩首帧_就是首帧() async throws {
        let desk = try Desk(chunkRows: 100)
        for scroll in [0, 300, 650] { #expect(try await desk.take.accept(page.frame(at: scroll)) == .grew) }
        #expect(await desk.take.undo())
        #expect(await desk.take.undo())
        #expect(await desk.take.undo() == false)
        #expect(await desk.take.canUndo == false)
        let picture = try await desk.take.finish()
        #expect(try desk.pixels(picture) == page.rows(at: 0) && picture.seams.isEmpty)
        await desk.close(picture)
    }
    @Test func 迟到的帧不看_尺寸变了抛过期() async throws {
        let desk = try Desk()
        #expect(try await desk.take.accept(page.frame(at: 0, time: 1)) == .grew)
        #expect(try await desk.take.accept(page.frame(at: 100, time: 0.5)) == .unchanged)
        await #expect(throws: ActionError.stale) { _ = try await desk.take.accept(Page.frame(Array(page.rows(at: 100).dropLast()), time: 2)) }
        #expect(await desk.take.progress.height == page.viewport)
        await desk.close()
    }
    @Test func 到总长上限就停_已有的照样完成() async throws {
        let desk = try Desk(maxHeight: 1000)
        for scroll in [0, 390] { #expect(try await desk.take.accept(page.frame(at: scroll)) == .grew) }
        #expect(try await desk.take.accept(page.frame(at: 420)) == .limit)
        let picture = try await desk.take.finish()
        #expect(try desk.pixels(picture) == page.whole(to: 390))
        await desk.close(picture)
    }

    // MARK: 分块

    /// LIT-03：慢编码时最多两块在处理，多出来的帧先不比对，接上的行一行不少。
    @Test func 编码跟不上时最多两个分块_新帧先等着_放行后一行不缺() async throws {
        let gate = Gate(), desk = try Desk(gate: gate)
        let first = Task { try await desk.take.accept(page.frame(at: 0)) }   // 600 行要三块
        #expect(await eventually { gate.arrivals == 1 && desk.load.items == 2 })
        #expect(desk.load.bytes <= WorkLane.longImage.maxBytes && desk.files.isEmpty)
        #expect(try await desk.take.accept(page.frame(at: 200)) == .busy)
        #expect(try await desk.take.accept(page.frame(at: 390)) == .busy)
        await #expect(throws: ActionError.busy(nil, nil)) { _ = try await desk.take.finish() }
        try? await Task.sleep(for: .milliseconds(20))
        #expect(desk.load.items == 2 && gate.arrivals == 1)
        gate.open()
        #expect(try await first.value == .grew)
        let progress = await desk.take.progress
        #expect(progress.height == page.viewport + 390 && progress.seams.count == 1)                       // 只接了最新的那一帧
        let picture = try await desk.take.finish()
        #expect(try desk.pixels(picture) == page.whole(to: 390))
        await desk.close(picture)
    }
    @Test func 分块上限全应用共用_别处占满就等() async throws {
        let desk = try Desk(), bytes = WorkLane.longImage.maxBytes
        let other = try await desk.job.take(.longImage, bytes: bytes)
        let first = Task { try await desk.take.accept(page.frame(at: 0)) }
        #expect(await eventually { desk.center.waitingCount == 1 })
        other.release()
        #expect(try await first.value == .grew)
        await desk.close()
    }
    /// 磁盘满了之后一直往下滚，直到停住；返回停在哪里、还有哪一帧没接上。
    private func fill(_ desk: Desk) async throws -> (done: Int, next: Int) {
        for scroll in [0, 100] { #expect(try await desk.take.accept(page.frame(at: scroll)) == .grew) }
        desk.pressure.setFree(0)
        var done = 100
        for next in stride(from: 480, through: 1620, by: 380) {
            let outcome = try await desk.take.accept(page.frame(at: next))
            if outcome == .stuck(Self.failure) { return (done, next) }
            #expect(outcome == .grew)
            done = next
        }
        Issue.record("磁盘满了却一直在接")
        return (done, done)
    }
    @Test func 磁盘满了停在上一条接缝_重试后接着接_逐像素相等() async throws {
        let desk = try Desk(), (done, next) = try await fill(desk)
        #expect(await desk.take.progress.height == page.viewport + done)
        #expect(try await desk.take.accept(page.frame(at: next - 10)) == .stuck(Self.failure))
        #expect(try await desk.take.retry() == .stuck(Self.failure) && desk.load.items <= 2)
        desk.pressure.setFree(.max)
        #expect(try await desk.take.retry() == .grew)
        #expect(await desk.take.progress.height == page.viewport + next - 10)
        #expect(try await desk.take.accept(page.frame(at: next + 300)) == .grew)
        let picture = try await desk.take.finish()
        #expect(try desk.pixels(picture) == page.whole(to: next + 300))
        await desk.close(picture)
    }
    @Test func 磁盘一直满着也能完成_已确认的行都在() async throws {
        let desk = try Desk(), (done, _) = try await fill(desk)
        let picture = try await desk.take.finish()
        #expect(try desk.pixels(picture) == page.whole(to: done))
        await desk.close(picture)
    }
    /// 成图开着时留在内存里的分块不能占着全应用共用的处理位。
    @Test func 磁盘满着完成_成图没关也能再开一次() async throws {
        let desk = try Desk(), (done, _) = try await fill(desk)
        let picture = try await desk.take.finish()
        #expect(desk.load.items == 0 && desk.ledger.entries().contains { $0.label == "未存盘的长截图" && $0.bytes > 0 })
        desk.pressure.setFree(.max)
        let work = desk.center.service(for: desk.owner), job = try work.begin("长截图", .longCapture)
        let next = try ScrollTake(format: PageFormat(width: Page.width, scale: 1), root: desk.root, owner: desk.owner, workload: work, job: job, chunkRows: 256)
        let first = Task { try await next.accept(page.frame(at: 0)) }
        let isDone = await eventually { desk.center.waitingCount == 0 && desk.files.contains { _ in true } }
        #expect(isDone)
        #expect(try await first.value == .grew)
        await next.discard()
        job.finish()
        #expect(try desk.pixels(picture) == page.whole(to: done))   // 前一张不受影响
        await desk.close(picture)
    }
    @Test func 磁盘满时撤回_画面停在原处不接回来() async throws {
        let desk = try Desk(), (done, next) = try await fill(desk), here = page.frame(at: next - 10)
        #expect(try await desk.take.accept(here) == .stuck(Self.failure))
        #expect(await desk.take.undo())
        desk.pressure.setFree(.max)
        #expect(try await desk.take.retry() == .unchanged)
        #expect(try await desk.take.accept(here) == .unchanged)
        #expect(await desk.take.progress.height < page.viewport + done)
        await desk.close()
    }
    /// 侧边预览：只画变了的那一段，与整张里的同一段一致，已存盘的上半截不必再读。
    @Test func 拼接途中取一段缩略图() async throws {
        let desk = try Desk(), full = Page.width
        await #expect(throws: ActionError.stale) { _ = try await desk.take.thumbnail(0..<10, width: full) }
        for scroll in [0, 300, 700] { #expect(try await desk.take.accept(page.frame(at: scroll)) == .grew) }
        #expect(await eventually { desk.files.count >= 4 })
        let folder = try #require(FileManager.default.contentsOfDirectory(at: desk.root, includingPropertiesForKeys: nil).first)
        try FileManager.default.removeItem(at: folder.appending(path: desk.files[0]))
        let (height, seams) = await desk.take.progress
        #expect(Page.read(try await desk.take.thumbnail(seams[1]..<height, width: full)) == Array(page.whole(to: 700)[seams[1]...]))
        let small = try await desk.take.thumbnail(seams[1]..<height, width: 90)
        #expect(small.width == 90 && small.height == Int((Double(height - seams[1]) / 4).rounded()))
        #expect(await desk.take.undo())
        await #expect(throws: ActionError.stale) { _ = try await desk.take.thumbnail(seams[1]..<height, width: full) }
        let after = await desk.take.progress.height
        #expect(Page.read(try await desk.take.thumbnail(seams[1]..<after, width: full)) == Array(page.whole(to: 300)[seams[1]...]))
        #expect(try await desk.take.accept(page.frame(at: 500)) == .grew)   // 画过图不影响接着接
        await desk.close()
    }
    @Test func 画哪几行只读哪几块() async throws {
        let desk = try Desk()
        for scroll in [0, 300, 700, 1100] { #expect(try await desk.take.accept(page.frame(at: scroll)) == .grew) }
        let picture = try await desk.take.finish()
        let folder = try #require(FileManager.default.contentsOfDirectory(at: desk.root, includingPropertiesForKeys: nil).first)
        try FileManager.default.removeItem(at: folder.appending(path: desk.files[0]))
        let tail = picture.height - 300..<picture.height, image = try picture.image(tail, for: desk.owner)
        #expect(Page.read(try image.cgImage()) == Array(page.whole(to: 1100)[tail]))
        image.release()
        #expect(throws: ActionError.self) { _ = try picture.image(0..<10, for: desk.owner) }
        await desk.close(picture)
    }
    /// 分块交界处不能露出缝：整张同一个颜色，缩小后每个像素都还是它。
    @Test func 缩略图按比例_分块之间没有缝() async throws {
        let desk = try Desk(chunkRows: 77)
        #expect(try await desk.take.accept(Page.frame(Page.blank(600, 0xFF20_4060))) == .grew)
        let picture = try await desk.take.finish(), thumbnail = try picture.thumbnail(width: 100)
        #expect(thumbnail.width == 100 && thumbnail.height == 167)
        #expect(Set(Page.read(thumbnail).joined()) == [0xFF20_4060])
        await desk.close(picture)
    }

    /// 从前这时按撤回会被悄悄丢掉。
    @Test func 正在接时撤回_等接完就撤() async throws {
        let gate = Gate(), desk = try Desk(gate: gate)
        let first = Task { try await desk.take.accept(page.frame(at: 0)) }
        #expect(await eventually { gate.arrivals == 1 && desk.load.items == 2 })
        #expect(try await desk.take.accept(page.frame(at: 200)) == .busy)
        var undone: Bool?
        let undoing = Task { undone = await desk.take.undo() }
        try? await Task.sleep(for: .milliseconds(20))
        #expect(undone == nil)
        gate.open()
        #expect(try await first.value == .grew)
        await undoing.value
        #expect(undone == true)
        let progress = await desk.take.progress
        #expect(progress.height == page.viewport && progress.seams.isEmpty)
        await desk.take.discard()
        await desk.close()
    }
    @Test func 正在接时撤回又放弃_都能收场() async throws {
        let gate = Gate(), desk = try Desk(gate: gate)
        let first = Task { try await desk.take.accept(page.frame(at: 0)) }
        #expect(await eventually { gate.arrivals == 1 && desk.load.items == 2 })
        let undoing = Task { await desk.take.undo() }, leaving = Task { await desk.take.discard() }
        try? await Task.sleep(for: .milliseconds(20))
        gate.open()
        await leaving.value
        #expect(await undoing.value == false)
        await #expect(throws: ActionError.self) { _ = try await first.value }
        await desk.close()
    }

    // MARK: 收尾

    @Test func 放弃后内存与临时文件清零_正在接也一样() async throws {
        let gate = Gate(), desk = try Desk(gate: gate)
        let first = Task { try await desk.take.accept(page.frame(at: 0)) }
        #expect(await eventually { gate.arrivals == 1 && desk.load.items == 2 })
        let leaving = Task { await desk.take.discard() }
        gate.open()
        await leaving.value
        await #expect(throws: ActionError.self) { _ = try await first.value }
        await #expect(throws: ActionError.stale) { _ = try await desk.take.accept(page.frame(at: 0)) }
        await #expect(throws: ActionError.stale) { _ = try await desk.take.finish() }
        await desk.close()
    }
    @Test func 正在完成时放弃_等清完才返回_完成抛已取消() async throws {
        let gate = Gate(), desk = try Desk(chunkRows: 512, gate: gate)
        #expect(try await desk.take.accept(page.frame(at: 0)) == .grew)
        #expect(await eventually { gate.arrivals == 1 })
        let finishing = Task { try await desk.take.finish() }
        while true { do { _ = try await desk.take.thumbnail(0..<1, width: 1) } catch { break } }   // 已经开始完成
        var returned = 0
        let leaving = (0..<2).map { _ in Task { await desk.take.discard(); returned += 1 } }
        try? await Task.sleep(for: .milliseconds(20))
        #expect(returned == 0)
        gate.open()
        for task in leaving {
            await task.value
            #expect(desk.ledger.entries().map(\.label) == ["长截图"] && desk.files.isEmpty)
        }
        await #expect(throws: ActionError.cancelled) { _ = try await finishing.value }
        await desk.close()
    }
    @Test func 成图交出去之后放弃不动它() async throws {
        let desk = try Desk()
        #expect(try await desk.take.accept(page.frame(at: 0)) == .grew)
        let picture = try await desk.take.finish()
        await desk.take.discard()
        #expect(try desk.pixels(picture) == page.rows(at: 0))
        await desk.close(picture)
    }
    @Test func 组件停用后不再接_仍能清干净() async throws {
        let desk = try Desk()
        #expect(try await desk.take.accept(page.frame(at: 0)) == .grew)
        desk.owner.revoke()
        await #expect(throws: ActionError.disabled("capture.scroll")) { _ = try await desk.take.accept(page.frame(at: 350)) }
        await desk.close()
    }
    @Test func 一帧都没有时完成报错() async throws {
        let desk = try Desk()
        await #expect(throws: ActionError.failed(.capture, "没有截到画面")) { _ = try await desk.take.finish() }
        await desk.close()
    }
    /// 正式的分块大小走一遍：首帧比一个分块还高。
    @Test func 按正式的分块大小() async throws {
        let desk = try Desk(chunkRows: nil)
        var tall = page
        tall.viewport = 2300
        for scroll in [0, 800, tall.end] { #expect(try await desk.take.accept(tall.frame(at: scroll)) == .grew) }
        let picture = try await desk.take.finish()
        #expect(try desk.pixels(picture) == tall.whole(to: tall.end))
        await desk.close(picture)
    }
}
