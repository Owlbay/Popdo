import Contracts
import OCRCommon

/// 框选公式转 LaTeX。没有模型时先问，同意了才下载；有了就走取字那条路，只换引擎。
@MainActor final class FormulaFlow: OcrDesk {
    private static let key = "ocr.formula"
    private weak var component: OcrComponent?
    private let reading: any FormulaReading, owner: Owner, prompts: (any Prompts)?, notices: (any Notices)?
    /// `activity` 变了。
    private let onChange: @MainActor () -> Void
    private var watch: Subscription?
    /// 每次启用后，第一次框之前核对一遍磁盘上的模型。
    private var isChecked = false
    private var downloading: Task<Void, Never>?
    /// 从「公式模型已下载」上点的那一次。
    private var picking: Task<Void, Never>?

    init(_ component: OcrComponent, _ reading: any FormulaReading, owner: Owner, prompts: (any Prompts)?, notices: (any Notices)?, onChange: @escaping @MainActor () -> Void) {
        self.component = component; self.reading = reading; self.owner = owner; self.prompts = prompts; self.notices = notices; self.onChange = onChange
        watch = reading.changes.observe(onChange)
    }

    // MARK: 模型

    /// 能不能现在就框。没有模型时先问，同意了就开始下载，返回否；不要下载时抛 `.cancelled`。
    func isReady() async throws(ActionError) -> Bool {
        notices?.dismiss(key: Self.key)
        if downloading != nil {
            notices?.show(Notice(title: Wording.downloading, detail: Wording.percent(percent), key: Self.key, isOneLine: true), onButton: nil)
            return false
        }
        if reading.model == .ready {
            if !isChecked { isChecked = await reading.check() }
            if Task.isCancelled { throw .cancelled }
            if isChecked { return true }
        }
        guard let prompts else { throw .missing(Capability.prompts.id) }
        let answer = await prompts.ask(Question(title: Wording.askDownload, detail: Wording.aboutDownload(reading.downloadSize), buttons: [
            .init(id: "cancel", title: Wording.cancel, role: .cancel), .init(id: "download", title: Wording.download, role: .primary),
        ]))
        guard answer.button == "download", !Task.isCancelled else { throw .cancelled }
        download()
        return false
    }
    private func download() {
        guard downloading == nil, owner.isActive else { return }
        let hold = owner.ledger.hold(label: Wording.modelDownload, for: owner)
        // 可能要几分钟。普通的 `Task` 会算在「再试一次」引出的工作里，下完之前一直占着前台。
        downloading = Task.detached { await self.fetch(hold) }
        notices?.show(Notice(title: Wording.downloading, key: Self.key, isOneLine: true), onButton: nil)
        onChange()
    }
    private func fetch(_ hold: Hold) async {
        var failure: FormulaModelFailure?
        do throws(FormulaModelFailure) { try await reading.download() } catch { failure = error }
        hold.release()
        downloading = nil
        onChange()
        tell(failure)
    }
    private func tell(_ failure: FormulaModelFailure?) {
        guard let failure else {
            notices?.show(Notice(title: Wording.downloaded, tone: .done, button: Wording.pickFormula, key: Self.key, isOneLine: true)) { [weak self] in self?.pick() }
            return
        }
        guard let reason = Wording.reason(for: failure) else { notices?.dismiss(key: Self.key); return }
        notices?.show(Notice(title: Wording.notDownloaded, detail: reason, tone: .warning, button: Wording.tryAgain, key: Self.key)) { [weak self] in self?.download() }
    }
    /// 原来那次调用早已返回，停用要另外等它。
    private func pick() {
        guard picking == nil, let component else { return }
        picking = Task {
            defer { picking = nil }
            do throws(ActionError) { _ = try await component.perform(Invocation(action: OcrID.formula, source: .menu)) } catch {
                // 不在路由里，没有人替这里说原因。
                if let text = Wording.text(for: error) { notices?.show(Notice(title: text, tone: .warning, key: Self.key), onButton: nil) }
            }
        }
    }

    private var percent: Int { if case .downloading(let percent) = reading.model { percent } else { 0 } }
    /// 「正在运行」页上的那一行。
    var activity: Activity? {
        guard downloading != nil else { return nil }
        return Activity(id: "formula", title: Wording.modelDownload, symbol: "arrow.down.circle", detail: Wording.percent(percent),
                        fraction: Double(percent) / 100, state: .running, control: OcrID.stopFormula)
    }
    func cancelDownload() { downloading?.cancel() }
    func stop() async {
        downloading?.cancel(); picking?.cancel()
        await downloading?.value
        await picking?.value
    }

    // MARK: 给框选取字

    func recognizeOnDevice(_ image: ImageRef, progress: @escaping (_ done: Int, _ total: Int) -> Void) async throws(ActionError) -> Recognition {
        guard let component else { throw .cancelled }
        return try await component.recognize(image, with: reading.engine, following: nil, progress: progress)
    }
    /// 拿不准的照样转去校对窗口，对着原图改。
    func openReview(_ image: ImageRef, origin: OcrOrigin, result: Recognition?) throws(ActionError) {
        guard let component else { image.release(); throw .cancelled }
        try component.openReview(image, origin: origin, result: result)
    }
}
