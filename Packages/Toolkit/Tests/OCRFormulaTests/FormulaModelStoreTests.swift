import Contracts
import CryptoKit
import Foundation
import OCRCommon
@testable import OCRFormula
import Synchronization
import Testing
import ToolkitTestSupport
import Updates

/// 不联网的出口：一个地址对应一段字节，给到一半可以断开或停住。
final class FakeTransport: UpdateTransport {
    enum End: Sendable { case done, error(any Error), hang }
    private let state = Mutex((answers: [URL: (Data, End)](), asked: [URL]()))
    var asked: [URL] { state.withLock { $0.asked } }
    func set(_ url: URL, _ data: Data, _ end: End = .done) { state.withLock { $0.answers[url] = (data, end) } }
    func get(_ url: URL, limit: Int, waitsForNetwork: Bool, receive: @escaping @Sendable (Data) throws -> Void) async throws {
        guard let (data, end) = state.withLock({ $0.asked.append(url); return $0.answers[url] }) else { throw UpdateError.status(404) }
        let step = max(100, data.count / 100)
        for start in stride(from: 0, to: data.count, by: step) {
            guard min(start + step, data.count) <= limit else { throw UpdateError.tooLarge }
            try receive(data[start..<min(start + step, data.count)])
        }
        switch end {
        case .done: break
        case .error(let error): throw error
        case .hang: try await Task.sleep(for: .seconds(600))
        }
    }
}

/// 每次加载时，放好的那份在不在。
private final class Loads: Sendable {
    private let state = Mutex<[Bool]>([])
    var all: [Bool] { state.withLock { $0 } }
    func add(_ isPlaced: Bool) { state.withLock { $0.append(isPlaced) } }
}

/// 一个临时的组件缓存目录、几个字节的假模型和假出口。
@MainActor private final class ModelDesk {
    static let encoder = Data((0..<3000).map { UInt8(truncatingIfNeeded: $0 &* 31) }), decoder = Data((0..<1000).map { UInt8(truncatingIfNeeded: $0 &* 17) })
    static let encoderURL = URL(string: "https://github.com/test/encoder.bin")!, decoderURL = URL(string: "https://github.com/test/decoder.bin")!
    let folder = FileManager.default.temporaryDirectory.appending(path: "FormulaModel-\(UUID().uuidString)"), transport = FakeTransport(), source: FormulaSource
    let bench = Bench(), pressure: FakePressure, workload: any Workload
    let loads = Loads()
    var root: URL { folder.appending(path: "cache/formula-model") }
    var home: URL { root.appending(path: "test-2") }

    init() throws {
        let structure = folder.appending(path: "structure")
        for part in ["encoder.mlmodelc", "decoder.mlmodelc"] {
            try FileManager.default.createDirectory(at: structure.appending(path: part), withIntermediateDirectories: true)
            try Data(part.utf8).write(to: structure.appending(path: "\(part)/model.mil"))
        }
        try Data("[]".utf8).write(to: structure.appending(path: "vocabulary.json"))
        func weight(_ part: String, _ url: URL, _ data: Data) -> FormulaSource.Weight { .init(part: part, file: CheckedDownload(url: url, size: data.count, sha256: Data(SHA256.hash(data: data)))) }
        source = FormulaSource(tag: "test-2", weights: [weight("encoder.mlmodelc", Self.encoderURL, Self.encoder), weight("decoder.mlmodelc", Self.decoderURL, Self.decoder)], structure: structure)
        let work = bench.addWorkload()
        pressure = work.pressure; workload = work.center.service(for: bench.ledger.host)
        serveGood()
    }
    deinit { try? FileManager.default.removeItem(at: folder) }

    func serveGood() { transport.set(Self.encoderURL, Self.encoder); transport.set(Self.decoderURL, Self.decoder) }
    func store(whileLoading: @escaping @Sendable () async -> Void = {}) -> FormulaModelStore {
        FormulaModelStore(source, cache: folder.appending(path: "cache"), transport: transport, workload: workload) { [loads, home] _ in
            loads.add(FileManager.default.fileExists(atPath: home.path))
            await whileLoading()
        }
    }
    /// `formula-model/` 里的全部文件与目录，含点开头的。
    var files: Set<String> { Set((try? FileManager.default.subpathsOfDirectory(atPath: root.path)) ?? []) }
    func put(_ path: String) throws {
        let place = root.appending(path: path)
        try FileManager.default.createDirectory(at: place.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("旧的".utf8).write(to: place)
    }
}

@MainActor @Suite(.timeLimit(.minutes(1))) struct 公式模型的存放 {
    private let desk: ModelDesk
    init() throws { desk = try ModelDesk() }

    private func failure(_ store: FormulaModelStore) async -> FormulaModelFailure? {
        do throws(FormulaModelFailure) { try await store.download(); return nil } catch { return error }
    }

    @Test func 下载好了就拼成完整的一份_旧的都清掉() async throws {
        for old in ["test-1/vocabulary.json", ".partial-旧的/vocabulary.json"] { try desk.put(old) }
        let store = desk.store()
        var seen: [FormulaModelState] = []
        let watch = store.changes.observe { seen.append(store.model) }
        defer { watch.cancel() }
        #expect(store.model == .missing && store.downloadSize == 4000)
        try await store.download()
        #expect(desk.files == ["test-2", "test-2/vocabulary.json", "test-2/encoder.mlmodelc", "test-2/encoder.mlmodelc/model.mil", "test-2/encoder.mlmodelc/weights", "test-2/encoder.mlmodelc/weights/weight.bin",
                               "test-2/decoder.mlmodelc", "test-2/decoder.mlmodelc/model.mil", "test-2/decoder.mlmodelc/weights", "test-2/decoder.mlmodelc/weights/weight.bin"])
        #expect(try Data(contentsOf: desk.home.appending(path: "encoder.mlmodelc/weights/weight.bin")) == ModelDesk.encoder)
        #expect(try Data(contentsOf: desk.home.appending(path: "decoder.mlmodelc/weights/weight.bin")) == ModelDesk.decoder)
        #expect(desk.transport.asked == [ModelDesk.encoderURL, ModelDesk.decoderURL] && desk.loads.all == [true])
        // 两个文件合成一个进度，只增不减。
        let percents = seen.compactMap { if case .downloading(let percent) = $0 { percent } else { nil } }
        #expect(seen.last == .ready && store.model == .ready && percents.count == seen.count - 1 && percents.contains(75))
        #expect(zip(percents, percents.dropFirst()).allSatisfy { $0 < $1 })

        let next = desk.store()   // 下次启动
        #expect(next.model == .ready)
        #expect(await next.check())
        #expect(await failure(next) == nil && desk.transport.asked.count == 2)   // 已经有好的，不再下载
    }

    enum Trouble: String, CaseIterable { case changed, long, short, dropped, timedOut, missing, full }
    @Test(arguments: Trouble.allCases, [true, false]) func 下载不成时报对应的错_什么也不剩_可以再试(trouble: Trouble, isFirst: Bool) async throws {
        let url = isFirst ? ModelDesk.encoderURL : ModelDesk.decoderURL, good = isFirst ? ModelDesk.encoder : ModelDesk.decoder, half = Data(good.prefix(good.count / 2))
        var changed = good
        changed[changed.count / 2] ^= 1
        let expected: FormulaModelFailure
        switch trouble {
        case .changed: desk.transport.set(url, changed); expected = .rejected
        case .long: desk.transport.set(url, good + Data([0])); expected = .rejected
        case .short: desk.transport.set(url, Data(good.dropLast())); expected = .rejected
        case .dropped: desk.transport.set(url, half, .error(URLError(.networkConnectionLost))); expected = .offline
        case .timedOut: desk.transport.set(url, half, .error(URLError(.timedOut))); expected = .offline
        case .missing: desk.transport.set(url, Data(), .error(UpdateError.status(404))); expected = .unavailable
        case .full: desk.transport.set(url, half, .error(CocoaError(.fileWriteOutOfSpace))); expected = .noSpace("磁盘空间不足")
        }
        try desk.put(".partial-旧的/vocabulary.json")
        let store = desk.store()
        #expect(await failure(store) == expected)
        #expect(desk.files.isEmpty && store.model == .missing && desk.loads.all.isEmpty)
        desk.serveGood()
        #expect(await failure(store) == nil && store.model == .ready)
    }
    @Test func 没有网络与连不上分得开() async throws {
        for (error, expected) in [(URLError(.notConnectedToInternet), FormulaModelFailure.offline), (URLError(.timedOut), .unavailable), (URLError(.cannotConnectToHost), .unavailable)] {
            desk.transport.set(ModelDesk.encoderURL, Data(), .error(error))
            #expect(await failure(desk.store()) == expected, "\(error.code)")
        }
    }
    @Test func 空间不够时不发请求() async throws {
        let needs = Int64(4000 + 1 << 20), store = desk.store()
        desk.pressure.setFree(needs - 1)
        #expect(await failure(store) == .noSpace("磁盘空间不足"))
        #expect(desk.transport.asked.isEmpty && desk.files.isEmpty && store.model == .missing)
        desk.pressure.setFree(needs)
        #expect(await failure(store) == nil)
    }

    @Test(arguments: [true, false]) func 中途取消什么也不剩(isFirst: Bool) async throws {
        desk.transport.set(isFirst ? ModelDesk.encoderURL : ModelDesk.decoderURL, Data([1]), .hang)
        let store = desk.store(), task = Task { await failure(store) }
        #expect(await eventually { desk.transport.asked.count == (isFirst ? 1 : 2) })
        task.cancel()
        #expect(await task.value == .cancelled)
        #expect(desk.files.isEmpty && store.model == .missing)
    }
    /// 系统准备模型时不理会取消，这边不能跟着等。
    @Test func 加载时取消也马上停_什么也不剩() async throws {
        let gate = Gate(), store = desk.store { await gate.wait() }, task = Task { await failure(store) }
        #expect(await eventually { gate.arrivals == 1 })
        #expect(store.model != .ready)
        task.cancel()
        #expect(await task.value == .cancelled)
        #expect(desk.files.isEmpty && store.model == .missing)
        gate.open()
    }
    @Test func 正在下载时再点只有一次下载_核对也不打扰它() async throws {
        let gate = Gate(), store = desk.store { await gate.wait() }, task = Task { await failure(store) }
        #expect(await eventually { gate.arrivals == 1 })
        #expect(await failure(store) == .busy)
        #expect(await !store.check())
        gate.open()
        #expect(await task.value == nil)
        #expect(store.model == .ready && desk.transport.asked.count == 2)
    }

    @Test(arguments: ["改一个字节", "少一个字节", "没有了"]) func 放好的权重坏了_核对时删掉(how: String) async throws {
        let store = desk.store(), place = desk.home.appending(path: "decoder.mlmodelc/weights/weight.bin")
        try await store.download()
        #expect(await store.check())
        switch how {
        case "改一个字节": var data = ModelDesk.decoder; data[500] ^= 1; try data.write(to: place)
        case "少一个字节": try Data(ModelDesk.decoder.dropLast()).write(to: place)
        default: try FileManager.default.removeItem(at: place)
        }
        #expect(await !store.check())
        #expect(desk.files.isEmpty && store.model == .missing && desk.transport.asked.count == 2)
    }
}
