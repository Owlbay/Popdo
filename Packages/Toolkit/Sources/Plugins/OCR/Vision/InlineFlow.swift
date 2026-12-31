import AppKit
import Contracts
import Look
import Observation
import OCRCommon

/// 选区里的一次 OCR：从识别到复制、转去校对或撤掉。自己开的选区与截图的选区共用，两边的不同都在 `Door` 里。
@MainActor final class InlineFlow {
    struct Door {
        /// 弹确认框之前让选区让开，返回恢复用的闭包。
        let aside: () -> @MainActor () -> Void
        /// 不要这张卡了。截图的选区留着；自己的选区里没有别的，一起收。
        let dismiss: () -> Void
        /// 收起整个选区。
        let leave: () -> Void
        /// 撤掉卡，等用户重新选。
        var again: (() -> Void)?
        /// 对挪过的框再认一次。
        var confirm: () -> Void = {}
    }
    /// 让旁白读出来。测试换成只记录的。
    struct Voice {
        /// 卡看得见吗。还没挂上、选区让开时都看不见。
        var isSeen: @MainActor (NSView) -> Bool = { $0.window?.isVisible == true }
        var announce: @MainActor (String) -> Void = {
            NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested, userInfo: [.announcement: $0, .priority: NSAccessibilityPriorityLevel.high.rawValue])
        }
    }
    let model: ReviewModel
    private(set) var card: RegionCard!
    private let door: Door, voice: Voice, toReview: (ReviewModel) -> Void, retire: (ReviewModel) -> Void
    private(set) var isEnded = false
    /// 让开之后还没恢复。
    private var back: (@MainActor () -> Void)?
    /// 上一次念出来的话。
    private var spoken: String?
    /// 念过的是哪一份结果。用户改字、复制一段之后不再重念。
    private var heard: Int?

    /// - Parameter review: 模型连图带结果交给校对窗口，不重认。
    /// - Parameter retire: 用不着了，收掉模型。
    init(_ model: ReviewModel, door: Door, voice: Voice, review: @escaping (ReviewModel) -> Void, retire: @escaping (ReviewModel) -> Void) {
        self.model = model; self.door = door; self.voice = voice; toReview = review; self.retire = retire
        model.begin()
        card = RegionCard(model, act: { [weak self] in self?.act($0) }, copy: { [weak self] in self?.copy() }, review: { [weak self] in self?.review() })
        follow()
    }
    /// 读到的状态一变就再来一遍，直到收场。
    private func follow() {
        withObservationTracking { update() } onChange: { [weak self] in Task { @MainActor in self?.follow() } }
    }
    private func update() {
        guard !isEnded else { return }
        // 确认框关了：发出去了，或回到别的状态。
        if let back, model.phase != .recognizing(done: 0, total: 0) { self.back = nil; back() }
        card.update()
        speak()
    }
    /// 状态换了念一次。看不见时不算念过；挂上卡的人要再叫一次，第一个状态才念得到。
    func speak() {
        guard !isEnded else { return }
        let text = model.spoken ?? (model.phase == .ready ? model.rows.map(\.text).joined(separator: "\n") : nil)
        guard let text else { spoken = nil; return }
        guard text != spoken, voice.isSeen(card) else { return }
        spoken = text
        if model.spoken == nil {
            if heard == model.batch { return }
            heard = model.batch
        }
        voice.announce(text)
    }

    // MARK: 用户做的

    /// 回车，与点强调色的那个按钮一样。识别中没有主按钮，不起作用。
    func press() { card.primary?() }
    func act(_ act: ReviewStrip.Act) {
        guard !isEnded else { return }
        switch act {
        case .send: send()
        case .retry: if model.engine.info.needsConfirmation { send() } else { model.recognize() }
        case .recognize: if model.phase == .changed { door.confirm() } else { model.recognize() }
        case .cancel: door.dismiss(); close()
        case .dismiss: if model.hasText { model.hideNote() } else { door.dismiss(); close() }
        // 选区就是范围：缩小它就是重新框。
        case .again, .narrow: (door.again ?? door.dismiss)(); close()
        case .stop, .useSystem: model.act(act)
        }
    }
    private func send() {
        guard back == nil else { return }
        back = door.aside()
        spoken = nil   // 回来时要说清现在怎样，哪怕还是「还没发送」
        model.recognize()
    }
    private func copy() {
        guard !isEnded else { return }
        // 连按时后几次排在第一次后面，第一次写成就收场，它们随之取消，所以只写一次。没写成的原因在卡上，选区留着可以再试。
        model.copy { [weak self] isWritten in
            guard let self, isWritten, !isEnded else { return }
            door.leave(); close()
        }
    }
    func review() {
        guard !isEnded else { return }
        end()
        door.leave()   // 先收选区，它盖着一切
        toReview(model)
    }

    // MARK: 收场

    /// 停下识别，放掉图。卡由选区那边撤。
    func close() {
        guard !isEnded else { return }
        end()
        retire(model)
    }
    private func end() {
        isEnded = true
        back?(); back = nil
    }
}
