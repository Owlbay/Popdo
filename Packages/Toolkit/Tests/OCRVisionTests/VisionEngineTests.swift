import Contracts
import CoreGraphics
import Foundation
import OCRCommon
import OCRTestSupport
@testable import OCRVision
import Synchronization
import Testing
import ToolkitTestSupport

/// 数同时有几块、各占多少。
private final class Meter: Sendable {
    private let state = Mutex((now: 0, bytes: 0, most: 0, mostBytes: 0, total: 0))
    func enter(_ bytes: Int) { state.withLock { $0.now += 1; $0.bytes += bytes; $0.total += 1; $0.most = max($0.most, $0.now); $0.mostBytes = max($0.mostBytes, $0.bytes) } }
    func leave(_ bytes: Int) { state.withLock { $0.now -= 1; $0.bytes -= bytes } }
    var most: Int { state.withLock { $0.most } }
    var mostBytes: Int { state.withLock { $0.mostBytes } }
    var total: Int { state.withLock { $0.total } }
    var now: Int { state.withLock { $0.now } }
}
@MainActor private func image(_ width: Int, _ height: Int, scale: CGFloat = 1) throws -> ImageRef { try ImageRef(copying: TestImage.make(width: width, height: height), scale: scale, owner: Ledger().host) }

@MainActor @Suite(.serialized) struct 分块调度 {
    private func engine(_ meter: Meter, _ workload: (any Workload)?, pause: Duration = .milliseconds(5)) -> VisionEngine {
        var engine = VisionEngine(workload: workload)
        engine.read = { image, tile in
            let bytes = image.width * image.height * 4
            meter.enter(bytes)
            defer { meter.leave(bytes) }
            try await Task.sleep(for: pause)
            return [TileLine([.init("\(tile.column),\(tile.row)", frame: CGRect(x: tile.core.midX, y: tile.core.midY, width: 40, height: 20))], confidence: 1)]
        }
        return engine
    }
    @Test func 同时最多四块_合计不超过64MiB() async throws {
        let bench = Bench(plugin: "ocr", OcrStandIn.self), (center, _) = bench.addWorkload(), meter = Meter()
        let engine = engine(meter, center.service(for: bench.ledger.host))
        let first = try image(3000, 5000, scale: 2), second = try image(1200, 6000)
        let steps = Mutex<[Int]>([])
        // 两扇窗口同时识别，合起来也只占四个位置。
        async let one = engine.recognize(first, region: nil, following: ContentSource().current) { done, total in steps.withLock { $0.append(done); #expect(total == 15) } }
        async let two = engine.recognize(second, region: nil, following: ContentSource().current) { _, _ in }
        let (a, b) = try await (one, two)
        #expect(meter.most == 4 && meter.mostBytes <= 64 << 20 && meter.total == a.lines.count + b.lines.count && a.lines.count == 15)
        #expect(steps.withLock { $0.sorted() } == Array(0...15))
        #expect(bench.ledger.entries().isEmpty)
    }
    @Test func 没有调度服务时一次识别也最多四块() async throws {
        let meter = Meter()
        _ = try await engine(meter, nil).recognize(try image(3000, 3000), region: nil, following: ContentSource().current) { _, _ in }
        #expect(meter.most == 4 && meter.now == 0)
    }
    @Test func 取消后不再开新的块_处理位全部交还() async throws {
        let bench = Bench(plugin: "ocr", OcrStandIn.self), (center, _) = bench.addWorkload(), meter = Meter()
        let engine = engine(meter, center.service(for: bench.ledger.host), pause: .seconds(30)), picture = try image(3000, 5000)
        let task = Task { try await engine.recognize(picture, region: nil, following: ContentSource().current) { _, _ in } }
        #expect(await eventually { meter.now == 4 })
        task.cancel()
        await #expect(throws: OcrFailure.cancelled) { try await task.value }
        #expect(meter.total == 4 && meter.now == 0 && bench.ledger.entries().isEmpty)
    }
    @Test func 图中途释放就停下_不给半份结果() async throws {
        let picture = try image(3000, 5000), meter = Meter(), isReleased = Mutex(false)
        var engine = engine(meter, nil)
        // 图释放以后这四块才做完：靠碰巧看到「正在识别」的话，机器忙时会先全部做完。
        engine.read = { _, _ in
            meter.enter(0)
            defer { meter.leave(0) }
            while !isReleased.withLock({ $0 }) { try await Task.sleep(for: .milliseconds(1)) }
            return []
        }
        let task = Task { [engine] in try await engine.recognize(picture, region: nil, following: ContentSource().current) { _, _ in } }
        #expect(await eventually { meter.now == 4 })
        picture.release(); isReleased.withLock { $0 = true }
        await #expect(throws: OcrFailure.stale) { try await task.value }
        #expect(meter.total == 4 && meter.now == 0)
    }
    @Test func 只识别一块时_位置仍是整张图的() async throws {
        let meter = Meter(), region = CGRect(x: 100, y: 50, width: 300, height: 200)
        let found = try await engine(meter, nil).recognize(try image(3000, 3000), region: region, following: ContentSource().current) { _, _ in }
        #expect(meter.total == 1 && found.region == region && found.lines.first?.frame?.origin == CGPoint(x: 250, y: 150))
        await #expect(throws: OcrFailure.failed) { try await engine(meter, nil).recognize(try image(100, 100), region: CGRect(x: 200, y: 0, width: 10, height: 10), following: ContentSource().current) { _, _ in } }
    }
}

/// 二维码并进结果的规则，用替身的字和码。
@MainActor @Suite struct 二维码并入 {
    private func recognize(_ texts: [(String, CGRect)], codes: @escaping @Sendable () throws -> [OcrLine], region: CGRect? = nil) async throws -> (found: Recognition, areas: [CGRect]) {
        var engine = VisionEngine(workload: nil)
        let areas = Mutex<[CGRect]>([])
        engine.read = { _, _ in texts.map { TileLine([.init($0.0, frame: $0.1)], confidence: 0.5) } }
        engine.readCodes = { _, area in areas.withLock { $0.append(area) }; return try codes() }
        return (try await engine.recognize(try image(600, 600), region: region, following: ContentSource().current) { _, _ in }, areas.withLock { $0 })
    }
    @Test func 排在文字后面_码里误认的字去掉_编号接着排() async throws {
        let code = OcrLine(id: 0, "https://example.com", confidence: 1, frame: CGRect(x: 200, y: 100, width: 200, height: 200), isCode: true)
        let (found, _) = try await recognize([("扫码登录", CGRect(x: 200, y: 320, width: 120, height: 20)), ("回国", CGRect(x: 280, y: 180, width: 40, height: 20))], codes: { [code] })
        #expect(found.lines.map(\.text) == ["扫码登录", "https://example.com"] && found.lines.map(\.id) == [0, 1] && found.lines.map(\.isCode) == [false, true] && found.order == .certain)
    }
    @Test func 只找要认的那一块() async throws {
        let region = CGRect(x: 50, y: 60, width: 300, height: 200)
        #expect(try await recognize([], codes: { [] }, region: region).areas == [region])
    }
    @Test func 找码失败不连累文字() async throws {
        let (found, _) = try await recognize([("字", CGRect(x: 10, y: 10, width: 20, height: 20))], codes: { throw OcrFailure.failed })
        #expect(found.lines.map(\.text) == ["字"])
    }
}

/// 真的系统识别，输入是自己画的字。第一次用可能要十几秒。
/// GitHub 的机器上 Vision 每次都报错，连空白图也一样，所以只在本机跑。
@MainActor @Suite(.serialized, .timeLimit(.minutes(2)), .disabled(if: ProcessInfo.processInfo.environment["CI"] != nil, "CI 上系统识别不可用")) struct 系统识别 {
    private func recognize(_ picture: CGImage, scale: CGFloat = 1) async throws -> Recognition {
        let image = try ImageRef(copying: picture, scale: scale, owner: Ledger().host)
        return try await VisionEngine(workload: nil).recognize(image, region: nil, following: ContentSource().current) { _, _ in }
    }
    @Test func 空白图零行() async throws {
        let found = try await recognize(TextPicture.draw(width: 600, height: 300, [], font: TextPicture.mono(20)))
        #expect(found.lines.isEmpty && !isTrusted(found))
    }
    @Test(arguments: [false, true]) func 贴边小字只读选区且位置仍在原图(isDark: Bool) async throws {
        let picture = TextPicture.draw(width: 400, height: 140, [.init("Outside", x: 10, y: 20), .init("错误代码 E401", x: 90, y: 60)],
                                       font: TextPicture.system(12), ink: isDark ? .white : .black, paper: isDark ? .black : .white)
        let image = try ImageRef(copying: picture, scale: 1, owner: Ledger().host)
        let area = CGRect(x: 88, y: 61, width: 95, height: 14)
        let found = try await VisionEngine(workload: nil).recognize(image, region: area, following: ContentSource().current) { _, _ in }
        let line = try #require(found.lines.first)
        #expect(found.lines.count == 1 && line.text.contains("E401") && line.text.contains("错误"))
        let frame = try #require(line.frame)
        #expect(area.contains(frame) && abs(frame.midY - area.midY) < 4 && frame.minX < 96)
    }
    @Test func 两行英文都认出_评分顺序与位置都在() async throws {
        let texts = ["Login failed: incorrect password", "Permission denied (publickey)"], found = try await recognize(TextPicture.page(texts))
        #expect(found.lines.map(\.text) == texts && found.order == .certain && found.engine == .system && found.engineVersion == "vision.revision3" && found.isOnDevice)
        #expect(found.lines.allSatisfy { $0.confidence != nil } && isTrusted(found))
        let first = try #require(found.lines[0].frame), second = try #require(found.lines[1].frame)
        #expect(abs(first.minX - 24) < 12 && abs(first.midY - 35) < 14 && second.minY > first.maxY)
    }
    @Test func 中文与英文各行都认出() async throws {
        let texts = ["登录失败，请检查网络", "Retry the upload later", "识别结果可以修改"]
        #expect(try await recognize(TextPicture.page(texts)).lines.map(\.text) == texts)
    }
    /// 同一行里中英夹着写。这类行会有个别字认错（T23），所以只核对每行的几处关键字，不要求整行相同。
    @Test func 一行里中英混排也认得出() async throws {
        let rows = [("登录失败：Login failed，请重试 3 次", ["登录失败", "Login failed", "重试", "3"]), ("请把 Permission denied 发给管理员", ["请把", "Permission denied", "管理员"]), ("在 Settings 里打开网络", ["Settings", "打开网络"])]
        let found = try await recognize(TextPicture.draw(width: 1200, height: 220, rows.enumerated().map { .init($1.0, x: 24, y: 20 + CGFloat($0) * 60) }, font: TextPicture.system(30)))
        #expect(found.lines.count == rows.count && found.order == .certain, "\(found.lines.map(\.text))")
        for ((_, words), line) in zip(rows, found.lines) { #expect(words.allSatisfy(line.text.contains), "\(line.text)") }
    }
    @Test func 长图切块后不少于九成五的行() async throws {
        let words = ["alpha", "beta", "gamma", "delta", "kappa", "sigma", "omega", "theta"]
        let texts = (0..<230).map { "\(words[$0 % 8]) \($0 * 7) \(words[($0 * 3 + 1) % 8]) line \($0) of the long picture" }
        let picture = TextPicture.draw(width: 1600, height: 8000, texts.enumerated().map { .init($1, x: 420, y: 20 + CGFloat($0) * 34.5) }, font: TextPicture.mono(20))
        let found = try await recognize(picture, scale: 1), read = found.lines.map(\.text)
        let right = Set(texts).intersection(read)
        #expect(right.count >= 219 && read.count <= 230, "认对 \(right.count) / 230，共给出 \(read.count) 行，次序 \(found.order)，认错的 \(read.filter { !texts.contains($0) })")
        // 每行都压着左右接缝：拼对的行次序也对。
        #expect(read.filter { right.contains($0) } == texts.filter { right.contains($0) })
    }
    @Test func 双栏同文的行一行不少() async throws {
        let lines = (0..<6).flatMap { row in [CGFloat(40), 900].map { TextPicture.Line("Same words here", x: $0, y: 40 + CGFloat(row) * 50) } }
        let found = try await recognize(TextPicture.draw(width: 1500, height: 400, lines, font: TextPicture.mono(24)))
        #expect(found.lines.count == 12 && Set(found.lines.map(\.text)) == ["Same words here"] && found.order == .uncertain(.columns), "\(found)")
    }
    @Test(arguments: [false, true]) func 二维码认出内容_旁边的字也在(isDark: Bool) async throws {
        let text = "WIFI:T:WPA;S:办公室;P:test;;", paper = isDark ? CGColor.black : .white, ink = isDark ? CGColor.white : .black
        let words = TextPicture.draw(width: 700, height: 400, [.init("Scan to join", x: 400, y: 180)], font: TextPicture.mono(30), ink: ink, paper: paper)
        let context = CGContext(data: nil, width: 700, height: 400, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.draw(words, in: CGRect(x: 0, y: 0, width: 700, height: 400))
        context.interpolationQuality = .none
        context.draw(try #require(TextPicture.code(text, isDark: isDark)), in: CGRect(x: 60, y: 60, width: 280, height: 280))
        let found = try await recognize(#require(context.makeImage()), scale: 2)
        #expect(found.lines.map(\.text) == ["Scan to join", text] && found.lines.last?.isCode == true, "\(found.lines)")
        #expect(found.lines.last?.frame.map { CGRect(x: 50, y: 50, width: 300, height: 300).contains($0) } == true && isTrusted(found))
    }
    @Test func 取消后一秒内返回() async throws {
        let texts = (0..<200).map { "row \($0) alpha beta gamma" }, picture = TextPicture.page(texts), image = try ImageRef(copying: picture, scale: 1, owner: Ledger().host)
        let task = Task { try await VisionEngine(workload: nil).recognize(image, region: nil, following: ContentSource().current) { _, _ in } }
        try await Task.sleep(for: .milliseconds(150))
        let start = ContinuousClock.now
        task.cancel()
        await #expect(throws: OcrFailure.cancelled) { try await task.value }
        #expect(ContinuousClock.now - start < .seconds(1))
    }
}
