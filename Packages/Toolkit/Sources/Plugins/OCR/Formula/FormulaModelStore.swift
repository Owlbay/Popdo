import Contracts
import CryptoKit
import Foundation
import OCRCommon
import Updates
import Words

/// 公式模型的下载、核对与存放。`<标签>/` 只由核对通过的 `.partial-…/` 改名得到，所以它在就是完整的。
@MainActor public final class FormulaModelStore: FormulaReading {
    public let changes = ChangeSignal()
    public private(set) var model: FormulaModelState { didSet { if model != oldValue { changes.send() } } }
    public var engine: any OcrEngine { current }
    public var downloadSize: Int { source.size }

    private let source: FormulaSource, root: URL, transport: any UpdateTransport, workload: (any Workload)?
    private let prepare: @Sendable (FormulaEngine) async -> Void
    private var current: FormulaEngine, checking: Task<Bool, Never>?, round = 0
    private var home: URL { root.appending(path: source.tag) }

    /// - Parameter cache: OCR 组件自己的 `cache/`，只用其中的 `formula-model/`。
    public convenience init(cache: URL, transport: any UpdateTransport, workload: (any Workload)?) {
        self.init(.current, cache: cache, transport: transport, workload: workload) { await $0.prepare() }
    }
    /// - Parameter prepare: 下载好以后先加载一次。
    init(_ source: FormulaSource, cache: URL, transport: any UpdateTransport, workload: (any Workload)?, prepare: @escaping @Sendable (FormulaEngine) async -> Void) {
        self.source = source; self.transport = transport; self.workload = workload; self.prepare = prepare
        root = cache.appending(path: "formula-model")
        let home = root.appending(path: source.tag)
        current = FormulaEngine(workload: workload, folder: home)
        model = FileManager.default.fileExists(atPath: home.path) ? .ready : .missing
    }

    // MARK: 核对

    public func check() async -> Bool {
        if case .downloading = model { return false }
        if let checking { return await checking.value }
        let task = Task { [home, source] in
            let isGood = await Self.keepsGood(home, source)
            checking = nil
            if !isGood { current = FormulaEngine(workload: workload, folder: home) }   // 旧的可能已经读进了坏的那份
            if case .downloading = model { return isGood }
            model = isGood ? .ready : .missing
            return isGood
        }
        checking = task
        return await task.value
    }
    /// 重算两个权重的 SHA-256，不对就整份删掉。
    @concurrent private static func keepsGood(_ home: URL, _ source: FormulaSource) async -> Bool {
        guard FileManager.default.fileExists(atPath: home.path) else { return false }
        let isGood = source.weights.allSatisfy { weight in
            guard let data = try? Data(contentsOf: weight.place(in: home), options: .mappedIfSafe) else { return false }
            return data.count == weight.file.size && Data(SHA256.hash(data: data)) == weight.file.sha256
        }
        if !isGood { try? FileManager.default.removeItem(at: home) }
        return isGood
    }

    // MARK: 下载

    public func download() async throws(FormulaModelFailure) {
        if case .downloading = model { throw .busy }
        round += 1
        model = .downloading(percent: 0)
        do {
            _ = await checking?.value   // 它可能正要删掉坏的那份
            if await !Self.keepsGood(home, source) { try await bring() }
            model = .ready
        } catch {
            let failure = failure(for: error)
            model = .missing
            throw failure
        }
    }
    private func bring() async throws {
        let round = round
        try await Self.fetch(source, into: root, transport, workload) { percent in Task { @MainActor in self.advance(to: percent, round) } }
        let new = FormulaEngine(workload: workload, folder: home)
        do { try await load(new) } catch {
            try? FileManager.default.removeItem(at: home)
            throw error
        }
        current = new
    }
    private func advance(to percent: Int, _ round: Int) {
        guard round == self.round, case .downloading(let old) = model, percent > old else { return }
        model = .downloading(percent: percent)
    }
    /// 系统准备模型可能要几十秒，中途不理会取消，所以另开任务，取消时不等它。加载不成不算失败。
    private func load(_ engine: FormulaEngine) async throws {
        let (loading, end) = AsyncStream<Never>.makeStream()
        Task { [prepare] in await prepare(engine); end.finish() }
        for await _ in loading {}
        try Task.checkCancellation()
    }
    /// 返回时已经在 `<标签>/`；抛错时自己建的都删掉了。
    @concurrent private static func fetch(_ source: FormulaSource, into root: URL, _ transport: any UpdateTransport, _ workload: (any Workload)?,
                                          progress: @escaping @Sendable (Int) -> Void) async throws {
        let files = FileManager.default, partial = root.appending(path: ".partial-\(UUID().uuidString)")
        remove(in: root) { $0.hasPrefix(".partial-") }
        do {
            try Task.checkCancellation()
            guard let structure = source.structure else { throw CocoaError(.fileNoSuchFile) }
            try files.createDirectory(at: partial, withIntermediateDirectories: true)
            try await workload?.ensureSpace(Int64(source.size + 1 << 20), at: partial)
            for name in source.weights.map(\.part) + [FormulaSource.vocabulary] { try files.copyItem(at: structure.appending(path: name), to: partial.appending(path: name)) }
            var done = 0
            for weight in source.weights {
                let place = weight.place(in: partial), before = done
                try files.createDirectory(at: place.deletingLastPathComponent(), withIntermediateDirectories: true)
                try await weight.file.fetch(to: place, over: transport) { progress((before * 100 + weight.file.size * $0) / source.size) }
                done += weight.file.size
            }
            try Task.checkCancellation()
            try files.moveItem(at: partial, to: root.appending(path: source.tag))
        } catch {
            try? files.removeItem(at: partial)
            throw error
        }
        remove(in: root) { $0 != source.tag }
    }
    private nonisolated static func remove(in root: URL, where matches: (String) -> Bool) {
        for name in (try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? [] where matches(name) { try? FileManager.default.removeItem(at: root.appending(path: name)) }
    }

    private func failure(for error: any Error) -> FormulaModelFailure {
        if Task.isCancelled { return .cancelled }
        switch error {
        case is CancellationError, ActionError.cancelled, ActionError.disabled: return .cancelled
        case ActionError.failed(.diskFull, let text): return .noSpace(text)
        case CocoaError.fileWriteOutOfSpace: return .noSpace(tr("磁盘空间不足"))
        case UpdateError.tooLarge, UpdateError.wrongArchive: return .rejected
        case URLError.notConnectedToInternet, URLError.dataNotAllowed, URLError.internationalRoamingOff, URLError.networkConnectionLost: return .offline
        // 收到过内容才是中途断了，否则是连不上 GitHub。
        case URLError.timedOut: if case .downloading(let percent) = model, percent > 0 { return .offline }; return .unavailable
        default: return .unavailable
        }
    }
}
