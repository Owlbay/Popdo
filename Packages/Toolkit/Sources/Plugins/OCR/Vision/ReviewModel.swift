import Contracts
import CoreGraphics
import Foundation
import OCRCommon

/// 一次校对：一张图、识别的范围、用哪个引擎，以及认出来、可以改的那些行。不碰窗口。
@MainActor @Observable final class ReviewModel {
    struct Services {
        let owner: Owner, runs: OcrRuns, system: any OcrEngine
        var clipboard: (any Clipboard)?, handoff: (any ActionHandoff)?, reveal: (any Revealing)?, source: (any OcrEngineSource)?
    }
    struct Row: Identifiable, Equatable {
        let id: Int
        var text: String
        let confidence: Double?, frame: CGRect?
        var isOn = false
        /// 用户自己多打出来的一行，图上没有它。
        var isAdded = false
        /// 没有评分不等于认错，不标。
        var isDoubtful: Bool { confidence.map { $0 < OcrTuning.reviewMark } ?? false }
    }
    enum Phase: Equatable {
        /// 外接引擎要用户点了才发。
        case unsent
        case recognizing(done: Int, total: Int)
        case ready
        case failed(OcrFailure)
        /// 取消之后。旧结果在开始时就丢了，没有「回到上一份」。
        case stopped
        /// 来源的图改过。图与文字都已经放掉，里面可能有刚被遮住的内容。
        case changed
    }

    let origin: OcrOrigin
    /// 别人交来的只是识别行时没有图，也就不能重新识别。
    let hasPicture: Bool
    private(set) var picture: ImageRef?
    private(set) var region: CGRect?
    private(set) var phase = Phase.stopped
    private(set) var rows: [Row] = []
    /// 换了一份结果就加一；改字、改勾选不算。
    private(set) var batch = 0
    private(set) var order = Recognition.Order.certain
    /// 顺序提醒看过了，不再显示。
    private(set) var isNoteHidden = false
    /// 复制或交给翻译没有办成的原因。
    private(set) var problem: String?
    /// 刚复制好，主按钮换一会儿字。
    private(set) var isCopied = false
    /// 正在原图上拖范围。
    var isCropping = false
    /// 键盘停着的行。
    var focused: Int?
    /// 只影响这扇窗口，不写回偏好（OCR-02）。
    var style: OcrPreferences.CopyStyle
    private(set) var engine: any OcrEngine
    private(set) var engines: [any OcrEngine] = []
    /// 首选的服务找不到。用户自己选定一个之前不识别，也不冒充已经换成了系统（SVC-01）。
    private(set) var isEngineMissing = false
    /// 收识别行的那个翻译动作；没有就不显示按钮。
    private(set) var translation: ActionDescriptor?

    /// 图、范围、引擎合在一起。任一变了，在途的识别就到不了界面。
    @ObservationIgnored private let inputs = ContentSource()
    /// 图从哪一版来。交给翻译的也跟着它，不跟这扇窗口：改勾选不该让译文作废，窗口关了译文还要继续跟着图。
    @ObservationIgnored private(set) var version: ContentVersion?
    @ObservationIgnored private var watch: Subscription?
    @ObservationIgnored private let services: Services
    @ObservationIgnored private var run: Task<Void, Never>?
    @ObservationIgnored private var copying: Task<Void, Never>?
    /// 还没停下的全部工作。收场时逐个等，账本上才会归零。
    @ObservationIgnored private var tasks: [UUID: Task<Void, Never>] = [:]
    @ObservationIgnored private var subscriptions: [Subscription] = []
    private(set) var isClosed = false

    /// - Parameter image: 从这里起归它，收场或来源改过时放掉。
    init(_ image: ImageRef?, origin: OcrOrigin, version: ContentVersion?, style: OcrPreferences.CopyStyle, services: Services) {
        picture = image; hasPicture = image != nil
        self.origin = origin; self.version = version; self.style = style; self.services = services
        engine = services.system
        refreshEngines(); refreshTranslation()
        if let preferred = services.source?.preferred {
            if let found = engines.first(where: { $0.info.id == preferred }) { engine = found } else { isEngineMissing = true }
        }
        if let source = services.source { subscriptions.append(source.changes.observe { [weak self] in self?.enginesChanged() }) }
        if let handoff = services.handoff { subscriptions.append(handoff.changes.observe { [weak self] in self?.refreshTranslation() }) }
        watchSource()
    }
    private func watchSource() { watch = version?.onOutdated { [weak self] in self?.checkSource() } }
    private func refreshEngines() { engines = [services.system] + (services.source?.engines ?? []) }
    /// 正在用的那个改了名、测试通过或不能用了，都当场跟上。
    private func enginesChanged() {
        refreshEngines()
        guard let now = engines.first(where: { $0.info.id == engine.info.id }) else { return }
        let isSettled = now.info.problem == engine.info.problem
        engine = now
        guard !isSettled, picture != nil else { return }
        switch phase { case .unsent, .failed(.unavailable): restart(); default: break }
    }
    private func refreshTranslation() {
        let found = services.handoff?.actions(at: .resultPanel, for: .lines, target: nil).first { $0.id == "translate.text" }
        if found?.id != translation?.id { translation = found }
    }
    var canOpenServices: Bool { services.source != nil && services.reveal != nil }
    func openServices() { services.reveal?.reveal(.services(purpose: "ocr")) }

    // MARK: 识别

    /// 打开之后：该确认的等用户点，其余马上开始。
    func begin() { restart() }
    /// 别处交来的现成结果，不重新识别。当前引擎跟着结果走，不跟首选：不然本机认的会写成首选的外接服务，评分标记也没了。
    func show(_ result: Recognition) {
        engine = engines.first { $0.info.id == result.engine } ?? services.system
        isEngineMissing = false
        fill(result)
    }
    private func fill(_ result: Recognition) {
        guard checkSource() else { return }
        clear()
        region = result.region
        rows = result.lines.map { Row(id: $0.id, text: $0.text, confidence: $0.confidence, frame: $0.frame) }
        order = result.order
        phase = .ready
    }
    func show(_ lines: [TextLine]) {
        show(Recognition(lines: lines.enumerated().map { OcrLine(id: $0, $1.text, confidence: $1.confidence, frame: $1.frame) }, order: .unknown,
                         engine: .system, engineVersion: "", isOnDevice: true))
    }
    /// 同一个来源又交来一张。版本没变就还是原来那次校对，改过的字都留着。
    func replace(_ image: ImageRef, version: ContentVersion) {
        if version == self.version, phase != .changed { return image.release() }
        run?.cancel()
        picture?.release()
        picture = image; region = nil
        self.version = version
        phase = .stopped   // 离开「图片改过了」，否则下面的检查会把新图也挡住
        watchSource()
        restart()
    }
    private func restart() {
        guard checkSource() else { return }
        inputs.advance()
        run?.cancel()
        clear()
        if isEngineMissing { phase = .failed(.unavailable("")) } else if engine.info.problem != nil { phase = .failed(.unavailable(engine.info.title)) } else if engine.info.needsConfirmation { phase = .unsent } else { recognize() }
    }
    /// 「识别」「重试」「发送…」。
    func recognize() {
        guard checkSource(), let picture else { return }
        let version = inputs.advance(), previous = run, engine = engine, region = region
        previous?.cancel()
        clear()
        phase = .recognizing(done: 0, total: 0)
        run = track { [weak self, services] in
            await previous?.value
            guard version.isCurrent else { return }
            let result = await services.runs.recognize(picture, region: region, with: engine, following: version) { done, total in
                if version.isCurrent { self?.phase = .recognizing(done: done, total: total) }
            }
            guard let self, version.isCurrent, checkSource() else { return }
            switch result {
            case .success(let found): fill(found)
            // 在确认框里取消：回到还没发送，零请求。
            case .failure(.cancelled): phase = engine.info.needsConfirmation ? .unsent : .stopped
            case .failure(let failure): phase = .failed(failure)
            }
        }
    }
    func stop() {
        guard case .recognizing = phase else { return }
        inputs.advance()
        run?.cancel()
        phase = engine.info.needsConfirmation ? .unsent : .stopped
    }
    /// 失败之后不重试。
    func giveUp() { if case .failed = phase { phase = .stopped } }
    /// 只对这扇窗口有效，不改首选。
    func choose(_ id: OcrEngineID) {
        guard hasPicture, let found = engines.first(where: { $0.info.id == id }), found.info.problem == nil, found.info != engine.info || isEngineMissing else { return }
        engine = found; isEngineMissing = false
        restart()
    }
    /// 顶栏的「缩小范围」：没有范围就去拖一个，已有就回到整张。
    func toggleRegion() {
        guard picture != nil else { return }
        if region == nil { isCropping.toggle() } else { crop(to: nil) }
    }
    /// - Parameter rect: 图内像素。太小的当成手滑，不算。
    func crop(to rect: CGRect?) {
        isCropping = false
        guard let picture else { return }
        let area = rect?.integral.intersection(CGRect(x: 0, y: 0, width: picture.width, height: picture.height))
        if let area, area.isNull || min(area.width, area.height) < 8 { return }
        region = area
        restart()
    }
    /// 开始新的一次时旧结果就丢掉。
    private func clear() {
        rows = []; batch += 1; order = .certain
        isNoteHidden = false; problem = nil; isCropping = false; focused = nil
    }

    /// 来源一改就由通知叫到这里。来源若在别的线程改，通知要排到主线程，所以收下结果和交出去之前再各查一次。只是关了不算改过。
    @discardableResult private func checkSource() -> Bool {
        guard !isClosed, phase != .changed else { return false }
        guard let version, version.isOutdated else { return true }
        inputs.advance()
        run?.cancel()
        clear()
        picture?.release(); picture = nil
        phase = .changed
        return false
    }

    // MARK: 校对

    var chosen: [Row] { rows.filter(\.isOn) }
    /// 没有勾选任何行时是全部行。
    private var outgoing: [Row] { let chosen = chosen; return chosen.isEmpty ? rows : chosen }
    var canSend: Bool { phase == .ready && outgoing.contains { !$0.text.isEmpty } }
    /// nil 即勾了一部分。
    var isAllOn: Bool? { let count = chosen.count; return count == 0 ? false : count == rows.count ? true : nil }

    func toggle(_ id: Int) {
        guard let index = rows.firstIndex(where: { $0.id == id }) else { return }
        rows[index].isOn.toggle()
    }
    func setAll(_ isOn: Bool) {
        guard rows.contains(where: { $0.isOn != isOn }) else { return }
        for index in rows.indices { rows[index].isOn = isOn }
    }
    func setText(_ text: String, of id: Int) {
        guard let index = rows.firstIndex(where: { $0.id == id }), rows[index].text != text else { return }
        rows[index].text = text
    }
    /// 全部文字当一整块来改，换行即分行：结果卡，与不分行的引擎。没改到的行评分与位置都留着，多打出来的行两样都没有。
    var plainText: String {
        get { rows.map(\.text).joined(separator: "\n") }
        set {
            guard newValue != plainText else { return }
            // 一行里可以有换行：二维码的内容不拆。
            func parts(_ row: Row) -> [String] { row.text.components(separatedBy: "\n") }
            var lines = newValue.components(separatedBy: "\n")[...], old = rows[...], head: [Row] = [], tail: [Row] = []
            while let row = old.first, lines.starts(with: parts(row)) { head.append(row); old.removeFirst(); lines.removeFirst(parts(row).count) }
            while let row = old.last, lines.reversed().starts(with: parts(row).reversed()) { tail.insert(row, at: 0); old.removeLast(); lines.removeLast(parts(row).count) }
            // 剩下的就是改到的。行数没变就各归各，变了就从前往后一行对一行。
            let isSame = old.reduce(0) { $0 + parts($1).count } == lines.count
            var next = (rows.map(\.id).max() ?? -1) + 1
            for var row in old where !lines.isEmpty {
                let count = isSame ? parts(row).count : 1
                row.text = lines.prefix(count).joined(separator: "\n")
                lines.removeFirst(count)
                head.append(row)
            }
            for line in lines { head.append(Row(id: next, text: line, confidence: nil, frame: nil, isAdded: true)); next += 1 }
            rows = head + tail
        }
    }
    func hideNote() { if problem != nil { problem = nil } else { isNoteHidden = true } }

    // MARK: 交出去

    /// - Parameter done: 写成了没有。中途收场就不再说。
    func copy(_ done: @escaping (Bool) -> Void = { _ in }) {
        guard checkSource(), canSend else { return done(false) }
        write(TextJoiner.text(outgoing.map { OcrLine(id: $0.id, $0.text, confidence: $0.confidence, frame: $0.frame) }, style), done)
    }
    /// 只复制选中的一段，看到什么就是什么。
    func copy(only text: String) {
        guard checkSource(), phase == .ready, !text.isEmpty else { return }
        write(text) { _ in }
    }
    private func write(_ text: String, _ done: @escaping (Bool) -> Void) {
        guard let clipboard = services.clipboard else { return done(false) }
        let previous = copying
        problem = nil
        copying = track { [weak self] in
            await previous?.value
            if Task.isCancelled { return }
            do throws(ActionError) { try await clipboard.write(.text(text)) } catch { self?.problem = Wording.text(for: error); return done(false) }
            guard let self, !isClosed else { return }
            isCopied = true
            done(true)
            if isClosed { return }
            track { [weak self] in
                try? await Task.sleep(for: .seconds(1.5))
                self?.isCopied = false
            }
        }
    }
    func translate() {
        guard checkSource(), canSend, let handoff = services.handoff, let translation else { return }
        // 来源只是关了时不带版本：路由只收仍是当前的，带过去会被当成过期而拒绝；关了也就不会再改，不必跟。
        let lines = outgoing.map { TextLine($0.text, confidence: $0.confidence, frame: $0.frame) }, version = version.flatMap { $0.isClosed ? nil : $0 }
        problem = nil
        track { [weak self] in
            do throws(ActionError) { try await handoff.perform(translation.id, at: .resultPanel, input: .lines(lines), version: version, target: nil) }
            // 途中图改过了，这扇窗口自己会说。
            catch { if error != .stale { self?.problem = Wording.text(for: error) } }
        }
    }

    // MARK: 收场

    @discardableResult private func track(_ body: @escaping @MainActor () async -> Void) -> Task<Void, Never> {
        let id = UUID(), task = Task { [weak self] in await body(); self?.tasks[id] = nil }
        tasks[id] = task
        return task
    }
    /// 放掉图、取消在途的工作。真正停下要另等 `finish()`。
    func close() {
        guard !isClosed else { return }
        isClosed = true
        subscriptions = []; watch = nil
        inputs.close()
        tasks.values.forEach { $0.cancel() }
        picture?.release(); picture = nil
        rows = []
    }
    func finish() async { while let task = tasks.values.first { await task.value } }
}
