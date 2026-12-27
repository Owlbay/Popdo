import Contracts
import TranslateCommon
import Words

/// 设备端翻译。缺语言包时停下等用户，不自己下载，也不转给别的引擎。
@MainActor final class SystemEngine: TranslationEngine {
    let routes = [RouteInfo(id: .system, title: TranslateSystemComponent.manifest.title, symbol: TranslateSystemComponent.manifest.symbol, isExternal: false)]
    let changes = ChangeSignal()
    /// 测试在第一次翻译之前换成替身。
    var translator: any SystemTranslator = AppleTranslator()
    /// 系统首选语言。
    var home: () -> LanguageID = { Languages.system() }

    private let owner: Owner
    /// 还没停下的，停用时要逐个等。
    private var runs: [ObjectIdentifier: SystemRun] = [:]
    init(owner: Owner) { self.owner = owner }

    /// 打开语言菜单时才查，由面板缓存到关窗。
    func languages(for route: TranslationRoute) async -> (from: [LanguageOption], to: [LanguageOption]) {
        let known = await translator.supported(), home = home()
        var options: [LanguageOption] = []
        for id in Languages.sorted(known, system: home) {
            let isMissing = if id == home { false } else { await translator.status(of: id, home: home) == .needsDownload }
            options.append(LanguageOption(id: id, needsDownload: isMissing))
        }
        return (options, options)
    }
    func start(_ request: TranslationRequest, on stage: any TranslationStage) -> any TranslationRun {
        let run = SystemRun(request, translator, home: home()), id = ObjectIdentifier(run), hold = owner.ledger.hold(label: tr(key: .init("translate.task", defaultValue: "翻译", comment: "正在译的这件事，名词：停不下来时写在「仍占用：」后面")), for: owner)
        runs[id] = run
        run.begin(on: stage) { [weak self] in
            hold.release()
            self?.runs[id] = nil
        }
        return run
    }
    /// 可重入：上一次没等到的仍在 `runs` 里。
    func stop() async {
        let all = Array(runs.values)
        for run in all { run.end(.failed(.engineClosed)) }
        for run in all { await run.task?.value }
    }
}

@MainActor private final class SystemRun: TranslationRun {
    let events: AsyncStream<TranslationEvent>
    private(set) var task: Task<Void, Never>?
    private let out: AsyncStream<TranslationEvent>.Continuation
    private let segments: [String], from: LanguageID?, to: LanguageID, translator: any SystemTranslator, home: LanguageID
    private var isOver = false, answer: CheckedContinuation<Void, Never>?

    init(_ request: TranslationRequest, _ translator: any SystemTranslator, home: LanguageID) {
        segments = request.segments; from = request.from.map(Languages.normalized); to = Languages.normalized(request.to)
        self.translator = translator; self.home = home
        (events, out) = AsyncStream.makeStream()
    }
    func begin(on stage: any TranslationStage, whenDone: @escaping @MainActor () -> Void) {
        task = Task {
            end(await outcome(on: stage))
            whenDone()
        }
    }
    func proceed() { answer?.resume(); answer = nil }
    func cancel() { end(.failed(.cancelled)) }
    /// 只有第一个终态算数。系统框架没停下来也当场结束。
    func end(_ event: TranslationEvent) {
        if isOver { return }
        send(event); out.finish()
        isOver = true
        task?.cancel()
        proceed()
    }
    private func send(_ event: TranslationEvent) { if !isOver { out.yield(event) } }

    private func outcome(on stage: any TranslationStage) async -> TranslationEvent {
        // 总是带着明确的源语言去翻译，系统因此不会自己弹出选语言的窗。
        var source = from
        if source == nil {
            let text = segments.joined(separator: "\n"), chinese = Languages.isChinese(to) ? to : home
            source = await translator.detect(text)
            // 「你好」简繁同形，认成哪一种都是猜。译成中文时它已经是了；译成别的就当是用户自己用的那种，免得去要另一种的语言包。
            if let guess = source, Languages.isChinese(guess), Languages.isChinese(chinese), Languages.reads(text, as: chinese) { source = chinese }
        }
        guard let from = source else { return .failed(.unknownLanguage) }
        if self.from == nil { send(.detected(from)) }
        if from == to { return .failed(.sameLanguage(to)) }   // 系统对相同的语言答的是「不支持」
        var status = await translator.status(from: from, to: to)
        while !isOver {
            let downloads = status == .needsDownload
            switch status {
            case .unsupported:
                // 两门都支持、只是这一对不行时（简体与繁体），不能说首选语言不支持。
                let known = await translator.supported()
                return .failed(.unsupported(!known.contains(from) ? from : !known.contains(to) ? to : await odd(from)))
            case .needsDownload:
                let language = await odd(from)
                send(.waiting(.pack(language)))
                if !isOver { await withCheckedContinuation { answer = $0 } }
                send(.working(.downloading(language)))
            case .installed: send(.working(.receiving))
            }
            if isOver { break }
            let comeBack = downloads ? stage.stepAside() : {}
            defer { comeBack() }
            do throws(TranslationFailure) {
                let parts = try await translator.translate(segments, from: from, to: to, allowsDownload: downloads, on: stage)
                return .finished(TranslationOutput(text: parts.joined(separator: "\n"), segments: parts, from: from))
            } catch {
                // 用户取消下载时系统抛什么没有文档，所以只看语言包到了没有：没到就回到「缺语言包」，到了就直接译。
                status = await translator.status(from: from, to: to)
                if !downloads, status == .installed { return .failed(error == .cancelled ? .server(nil) : error) }
            }
        }
        return .failed(.cancelled)
    }
    /// 缺语言包或配不上时怪哪一门。系统首选语言当作已有；两门都不是时，看源语言装了没有。
    private func odd(_ from: LanguageID) async -> LanguageID {
        if to == home { return from }
        if from == home { return to }
        return await translator.status(of: from, home: home) == .installed ? to : from
    }
}
