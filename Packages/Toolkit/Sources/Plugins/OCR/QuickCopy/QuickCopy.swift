import AppKit
import Contracts
import Look
import OCRCommon
import Selection

/// 框选取字并复制：框一块，认得准就直接进剪贴板，拿不准就转去校对。
/// 只用系统设备端识别，领不到外接服务，也不找翻译（QCK-06）。
@MainActor public final class QuickCopy: QuickCopying {
    /// 用到的全部外界。登记时凭它造上下文。
    public nonisolated static let needs: Set<CapabilityID> = [Capability.selection.id, Capability.clipboard.id, Capability.notices.id, Capability.preferences.id]
    private static let key = "ocr.quickCopy"
    /// 三块以上才算长图，值得报进度。
    private static let long = 3

    private enum Ending {
        /// 已经写进剪贴板。
        case copied([OcrLine])
        /// 图从这里起归接手的人。
        case unsure(ImageRef, Recognition)
        case empty, failed(String)
    }
    private let selection: (any SelectionService)?, clipboard: (any Clipboard)?, notices: (any Notices)?, preferences: (any Preferences)?
    /// 某块屏在 CG 全局坐标里的位置。
    private let bounds: (CGDirectDisplayID) -> CGRect
    private var session: (any SelectionSession)?
    private var isRunning = false
    /// 从提示上点了「重新选」「重试」。这时原来那次调用早已返回，停用要另外等它。
    private var again: Task<Void, Never>?

    public convenience init(context: ComponentContext) { self.init(context: context, bounds: CGDisplayBounds) }
    init(context: ComponentContext, bounds: @escaping (CGDirectDisplayID) -> CGRect) {
        selection = try? context.service(.selection)
        clipboard = try? context.service(.clipboard)
        notices = try? context.service(.notices)
        preferences = try? context.service(.preferences)
        self.bounds = bounds
    }

    public func run(_ call: Invocation, desk: any OcrDesk) async throws(ActionError) -> Content {
        try await pick(desk)
        return .empty
    }
    public func reveal() { session?.stepAside()() }
    public func stop() async {
        again?.cancel()
        await again?.value
    }

    private func pick(_ desk: any OcrDesk) async throws(ActionError) {
        guard let selection else { throw .missing(Capability.selection.id) }
        guard let clipboard else { throw .missing(Capability.clipboard.id) }
        // 选区层盖着一切，再报「正忙」只会压在它下面。
        if isRunning { throw .cancelled }
        isRunning = true
        defer { isRunning = false }
        notices?.dismiss(key: Self.key)
        let session = try await selection.begin(SelectionOptions(mode: .region, confirmsOnRelease: true))
        self.session = session
        defer { session.close(); self.session = nil }
        let (ending, target) = try await settle(session, clipboard, desk)
        session.close()   // 校对窗口与提示都会被选区层盖住
        switch ending {
        case .copied(let lines):
            // 只有一行时写出那一行。旁白不念它：取来的可能是不该当众念的。
            let one = lines.count == 1 ? lines[0].text : nil
            notices?.show(Notice(title: Wording.copied, detail: one ?? Wording.lines(lines.count), tone: .done, place: place(of: target), key: Self.key,
                                 isOneLine: true, isDetailCode: one != nil, spoken: Wording.copied(lines.count)), onButton: nil)
        case .unsure(let image, let found): try desk.openReview(image, origin: .screenshot, result: found)
        case .empty: try offer(Notice(title: Wording.empty, place: place(of: target), button: Wording.again, key: Self.key, isOneLine: true, showsIcon: false), desk)
        case .failed(let text): try offer(Notice(title: text, tone: .warning, place: place(of: target), button: Wording.retry, key: Self.key), desk)
        }
    }

    // MARK: 识别期间

    /// 认到有结论为止。期间选区还在：改了框就认新的那一块，按 Esc、点叉就结束。
    private func settle(_ session: any SelectionSession, _ clipboard: any Clipboard, _ desk: any OcrDesk) async throws(ActionError) -> (Ending, ScreenTarget) {
        var target = try await session.confirmed()
        let busy = StatusStrip.Content(.busy, Wording.recognizing, buttons: [.init(Wording.cancel, symbol: "xmark") { session.close() }])
        // 放进一层里：选区服务看到里面自带底板，就不再垫一块。
        let strip = StatusStrip(busy, width: 318), bar = NSStackView(views: [strip])
        session.attach(bar)
        strip.speak()
        while true {
            strip.content = busy
            let work = Task { [target] in await self.read(target, session, clipboard, desk, strip) }
            // 识别时继续听选区的动静。
            let watch = Task { [target] () -> Result<ScreenTarget, ActionError>? in
                while true {
                    do throws(ActionError) {
                        let next = try await session.confirmed()
                        if next == target { continue }   // 只是多按了一次回车
                        work.cancel()
                        return .success(next)
                    } catch {
                        if Task.isCancelled { return nil }
                        work.cancel()
                        return .failure(error)
                    }
                }
            }
            let result = await withTaskCancellationHandler { await work.value } onCancel: { work.cancel() }
            watch.cancel()
            let news = await watch.value
            switch result {
            case .success(.copied(let lines)?): return (.copied(lines), target)   // 已经写了，之后再按什么都算晚
            case .success(let ending?):
                if news == nil, !Task.isCancelled { return (ending, target) }
                if case .unsure(let image, _) = ending { image.release() }
            case .success(nil): break
            case .failure(let error): if news == nil { throw error }
            }
            if Task.isCancelled { throw .cancelled }
            if let news { target = try news.get() } else if let now = session.target, now != target { target = now } else { target = try await session.confirmed() }
        }
    }
    /// 取图、识别、判断，可信就写进剪贴板。返回 nil 表示这一块已经不算数。
    private func read(_ target: ScreenTarget, _ session: any SelectionSession, _ clipboard: any Clipboard, _ desk: any OcrDesk,
                      _ strip: StatusStrip) async -> Result<Ending?, ActionError> {
        var image: ImageRef?
        defer { image?.release() }
        do throws(ActionError) {
            do throws(ActionError) { image = try await session.image() } catch { if error == .stale { return .success(nil) }; throw error }
            let found = try await desk.recognizeOnDevice(image!) { done, total in
                if total >= Self.long { strip.content = .init(.wideProgress(Double(done) / Double(total), symbol: "arrow.down.doc"), Wording.progress(done, total), buttons: strip.content.buttons) }
            }
            guard try await isStill(target, session) else { return .success(nil) }
            if found.lines.isEmpty { return .success(.empty) }
            guard isTrusted(found) else {
                defer { image = nil }
                return .success(.unsure(image!, found))
            }
            try await clipboard.write(.text(TextJoiner.text(found.lines, OcrPreferences.load(from: preferences).copyStyle)))
            return .success(.copied(found.lines))
        } catch {
            guard case .failed(_, let text) = error else { return .failure(error) }
            // 失败也一样：这一块已经不要了，就别再拿它的失败打断新的那一块。
            do throws(ActionError) { return .success(try await isStill(target, session) ? .failed(text) : nil) } catch { return .failure(error) }
        }
    }
    /// 有了结论、收走选区之前问一次：要的还是不是这一块。
    /// 正拖着另一块时等松手再看，不在用户手里收走选区。松手没有通知，只在按着的这一会儿隔 50 毫秒看一次。
    private func isStill(_ target: ScreenTarget, _ session: any SelectionSession) async throws(ActionError) -> Bool {
        while session.isDragging, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(50)) }
        if Task.isCancelled { throw .cancelled }
        return session.target == target
    }

    // MARK: 提示

    /// 带一个重来按钮的提示。
    private func offer(_ notice: Notice, _ desk: any OcrDesk) throws(ActionError) {
        // 提示这项能力缺席时交给宿主说，不能让人以为已经复制好了。
        guard let notices else { throw .failed(.internalError, notice.title) }
        notices.show(notice) { [weak self, weak desk] in if let self, let desk { restart(desk) } }
    }
    private func restart(_ desk: any OcrDesk) {
        guard again == nil else { return }
        again = Task {
            defer { again = nil }
            do throws(ActionError) { try await pick(desk) } catch {
                if let text = Wording.text(for: error) { notices?.show(Notice(title: text, tone: .warning, key: Self.key), onButton: nil) }
            }
        }
    }
    /// 选区是那块屏的像素，提示要的是全局的点。
    private func place(of target: ScreenTarget) -> Notice.Place {
        guard case .region(let rect, let display) = target else { return .pointer }
        let origin = bounds(display.id).origin, scale = display.scale
        return .near(CGRect(x: origin.x + rect.minX / scale, y: origin.y + rect.minY / scale, width: rect.width / scale, height: rect.height / scale))
    }
}
