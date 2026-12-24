import AppKit
import NaturalLanguage
import SwiftUI
import TranslateCommon
import Translation

/// 对系统翻译框架的薄封装。15.0 起只能从视图里拿到会话，所以每次翻译挂一块看不见的视图，译完即撤。
struct AppleTranslator: SystemTranslator {
    func supported() async -> [LanguageID] {
        Array(Set(await LanguageAvailability().supportedLanguages.map { Languages.normalized($0.maximalIdentifier) }))
    }
    func status(from: LanguageID, to: LanguageID) async -> PackStatus {
        switch await LanguageAvailability().status(from: Locale.Language(identifier: from), to: Locale.Language(identifier: to)) {
        case .installed: .installed
        case .supported: .needsDownload
        case .unsupported: .unsupported
        @unknown default: .unsupported
        }
    }
    func detect(_ text: String) async -> LanguageID? { Self.guess(text, among: await supported()) }

    /// 单个英文词常被认成别的语言（Password 像葡萄牙语），所以只在 `known` 里挑，把握不到一半多就不猜。
    static func guess(_ text: String, among known: [LanguageID]) -> LanguageID? {
        func shares(_ limit: [NLLanguage]) -> [(id: LanguageID, share: Double)] {
            let recognizer = NLLanguageRecognizer()
            recognizer.languageConstraints = limit
            recognizer.processString(text)
            return recognizer.languageHypotheses(withMaximum: 100).map { (Languages.normalized($0.rawValue), $1) }.sorted { $0.share > $1.share }
        }
        // 真是系统不支持的语言要照实说：限定之后，加泰罗尼亚语会被十足把握地认成西班牙语。
        let others = shares([]).filter { !known.contains($0.id) }
        if let first = others.first, others.reduce(0, { $0 + $1.share }) > 0.98 { return first.id }
        let inside = shares(known.map(NLLanguage.init(rawValue:)))
        guard let best = inside.first else { return nil }
        // 「取消」「文件」简繁同形，两边各占一半；是中文这一点有把握就够。
        let share = best.id.hasPrefix("zh") ? inside.filter { $0.id.hasPrefix("zh") }.reduce(0) { $0 + $1.share } : best.share
        return share >= 0.55 ? best.id : nil
    }

    func translate(_ segments: [String], from: LanguageID, to: LanguageID, allowsDownload: Bool, on stage: any TranslationStage) async throws(TranslationFailure) -> [String] {
        let job = Job(segments: segments, from: from, to: to, allowsDownload: allowsDownload)
        let unmount = stage.mount(NSHostingView(rootView: Carrier(job: job)))
        defer { unmount() }
        return try await withTaskCancellationHandler { await job.result() } onCancel: { Task { @MainActor in job.finish(.failure(.cancelled)) } }.get()
    }

    /// 批量接口不保证次序，按段序号对回去；缺一段都不算数。
    static func align(_ replies: [(id: String?, text: String)], count: Int) -> [String]? {
        var parts = [String?](repeating: nil, count: count)
        for reply in replies {
            guard let index = reply.id.flatMap(Int.init), parts.indices.contains(index) else { return nil }
            parts[index] = reply.text
        }
        return parts.contains(nil) ? nil : parts.compactMap(\.self)
    }

    @MainActor private final class Job {
        nonisolated let segments: [String], from: LanguageID, to: LanguageID, allowsDownload: Bool
        private var done: Result<[String], TranslationFailure>?, waiter: CheckedContinuation<Result<[String], TranslationFailure>, Never>?
        init(segments: [String], from: LanguageID, to: LanguageID, allowsDownload: Bool) {
            self.segments = segments; self.from = from; self.to = to; self.allowsDownload = allowsDownload
        }
        func result() async -> Result<[String], TranslationFailure> { if let done { done } else { await withCheckedContinuation { waiter = $0 } } }
        /// 第一个算数。
        func finish(_ result: Result<[String], TranslationFailure>) {
            if done != nil { return }
            done = result
            waiter?.resume(returning: result); waiter = nil
        }
        /// 会话只在交给闭包的这段时间里有效，不存。
        nonisolated func run(_ session: TranslationSession) async {
            nonisolated(unsafe) let stoppable = session   // `cancel()` 本来就是给另一处叫停用的
            let result: Result<[String], TranslationFailure>
            do {
                let replies = try await withTaskCancellationHandler {
                    if allowsDownload { try await session.prepareTranslation() }
                    return try await session.translations(from: segments.enumerated().map { TranslationSession.Request(sourceText: $1, clientIdentifier: String($0)) })
                } onCancel: { if #available(macOS 26.0, *) { stoppable.cancel() } }
                result = AppleTranslator.align(replies.map { ($0.clientIdentifier, $0.targetText) }, count: segments.count).map(Result.success) ?? .failure(.badReply)
            } catch TranslationError.nothingToTranslate { result = .success(segments) }   // 只有数字、符号：原样就是译文
            catch { result = .failure(failure(error)) }
            await finish(result)
        }
        private nonisolated func failure(_ error: any Error) -> TranslationFailure {
            if #available(macOS 26.0, *), case TranslationError.alreadyCancelled = error { return .cancelled }
            return switch error {
            case is CancellationError: .cancelled
            case TranslationError.unsupportedSourceLanguage: .unsupported(from)
            case TranslationError.unsupportedTargetLanguage, TranslationError.unsupportedLanguagePairing: .unsupported(to)
            case TranslationError.unableToIdentifyLanguage: .unknownLanguage
            default: .server(nil)
            }
        }
    }
    private struct Carrier: View {
        let job: Job
        var body: some View {
            Color.clear.frame(width: 0, height: 0).accessibilityHidden(true)
                .translationTask(source: Locale.Language(identifier: job.from), target: Locale.Language(identifier: job.to), action: job.run)
        }
    }
}
