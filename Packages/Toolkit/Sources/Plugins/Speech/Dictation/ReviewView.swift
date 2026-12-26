import AppKit
import Look
import SwiftUI
import Words

/// 结果面板。
struct ReviewView: View {
    let model: PanelModel
    static let width: CGFloat = 460

    var body: some View {
        if let review = model.state.review {
            VStack(spacing: 0) {
                HStack(alignment: .top, spacing: 4) {
                    ReviewText(model: model, text: review.text, isEditable: !review.isBusy).padding(.top, 4)
                    PanelButtonView(look: .icon, title: tr("放弃"), symbol: "xmark") { model.send(.discard) }
                }
                .padding(EdgeInsets(top: 14, leading: 18, bottom: 0, trailing: 8))
                if let note = review.note { bar(note) }
                Divider()
                HStack(spacing: 8) {
                    HStack(spacing: 2) {
                        if review.canTranslate { PanelButtonView(look: .bare, title: tr("翻译"), symbol: "translate", isEnabled: review.canDeliver) { model.send(.translate) } }
                        PanelButtonView(look: .bare, title: tr("重录"), isEnabled: review.canRedo && !review.isBusy) { model.send(.redo) }
                    }
                    Spacer(minLength: 0)
                    if review.target != nil, !review.hasCopyFailed { PanelButtonView(look: .plain, title: tr("复制"), isEnabled: review.canDeliver) { model.send(.copy) } }
                    primary(review).layoutPriority(-1)
                }
                .padding(EdgeInsets(top: 0, leading: 10, bottom: 0, trailing: 12)).frame(height: 51)
            }
            .frame(width: Self.width)
        }
    }
    /// 应用名长得放不下时只写「插入」，整句仍给旁白和悬停提示。两种写法一样时只放一个：`ViewThatFits` 里重名会崩。
    @ViewBuilder private func primary(_ review: PanelState.Review) -> some View {
        if review.shortPrimary == review.primary { deliver(review, review.primary) }
        else { ViewThatFits(in: .horizontal) { deliver(review, review.primary); deliver(review, review.shortPrimary) } }
    }
    private func deliver(_ review: PanelState.Review, _ title: String) -> some View {
        PanelButtonView(look: .primary, title: title, name: review.primary, isEnabled: review.canDeliver) { model.send(.deliver) }.identified
    }
    private func bar(_ note: Note) -> some View {
        HStack(spacing: 9) {
            Image(systemName: "exclamationmark.triangle").font(.system(size: 14)).frame(width: 17).foregroundStyle(.warning).accessibilityHidden(true)
            Text(note.text).font(.system(size: 13)).frame(maxWidth: .infinity, alignment: .leading)
            if note.hasAllow { PanelButtonView(look: .plain, title: tr("去允许")) { model.send(.allow) } }
        }
        .padding(EdgeInsets(top: 6, leading: 12, bottom: 6, trailing: 6)).frame(minHeight: 40)
        .background(.warningFill, in: .rect(cornerRadius: 9))
        .padding(EdgeInsets(top: 10, leading: 12, bottom: 12, trailing: 12))
    }
}

/// 可改的文字。用 `NSTextView`：回车和 Esc 要在输入法用不着时才归面板。
struct ReviewText: NSViewRepresentable {
    let model: PanelModel, text: String, isEditable: Bool
    /// 最少 96 高；再长到这么高就滚动，不把面板撑出屏幕。
    static let height: ClosedRange<CGFloat> = 92...264

    func makeCoordinator() -> Coordinator { Coordinator(model) }
    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView(), view = ReviewTextView()
        view.coordinator = context.coordinator
        view.delegate = context.coordinator
        scroll.documentView = view
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        view.replace(with: text)
        return scroll
    }
    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let view = scroll.documentView as? ReviewTextView else { return }
        view.isEditable = isEditable
        if view.string != text { view.replace(with: text) }
    }
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSScrollView, context: Context) -> CGSize? {
        guard let width = proposal.width, width.isFinite, width > 0, let view = nsView.documentView as? ReviewTextView else { return nil }
        return CGSize(width: width, height: min(max(view.height(for: width), Self.height.lowerBound), Self.height.upperBound))
    }

    @MainActor final class Coordinator: NSObject, NSTextViewDelegate {
        let model: PanelModel
        var isReplacing = false
        init(_ model: PanelModel) { self.model = model }

        func textDidChange(_ notification: Notification) {
            guard !isReplacing, let view = notification.object as? NSTextView else { return }
            model.send(.edit(view.string))
        }
        /// 粘贴进来的换行换成空格（MIC-06）。
        func textView(_ view: NSTextView, shouldChangeTextIn range: NSRange, replacementString text: String?) -> Bool {
            guard let text, text.contains(where: \.isNewline) else { return true }
            view.insertText(Wording.oneLine(text), replacementRange: range)
            return false
        }
        /// 组词时输入法没用掉的回车、Esc 也会到这里：吞掉，字还没定，不能算交付或放弃。
        func textView(_ view: NSTextView, doCommandBy selector: Selector) -> Bool {
            let isComposing = view.hasMarkedText()
            switch selector {
            case #selector(NSResponder.insertNewline), #selector(NSResponder.insertLineBreak), #selector(NSResponder.insertNewlineIgnoringFieldEditor): if !isComposing { model.send(.deliver) }
            case #selector(NSResponder.cancelOperation): if !isComposing { model.send(.discard) }
            case #selector(NSResponder.insertTab): view.window?.selectNextKeyView(nil)
            case #selector(NSResponder.insertBacktab): view.window?.selectPreviousKeyView(nil)
            default: return false
            }
            return true
        }
    }
}
final class ReviewTextView: NSTextView {
    weak var coordinator: ReviewText.Coordinator?
    private static let look: [NSAttributedString.Key: Any] = {
        let line = NSMutableParagraphStyle()
        line.minimumLineHeight = 26.4; line.maximumLineHeight = 26.4
        return [.font: NSFont.systemFont(ofSize: 16), .foregroundColor: NSColor.labelColor, .paragraphStyle: line, .baselineOffset: 3]
    }()
    convenience init() {
        self.init(usingTextLayoutManager: false)
        isRichText = false
        allowsUndo = true
        drawsBackground = false
        textContainerInset = .zero
        textContainer?.lineFragmentPadding = 0
        textContainer?.widthTracksTextView = true
        isVerticallyResizable = true
        maxSize = CGSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
        autoresizingMask = .width
        // 听写得到的就是要交付的字，不替用户改标点。
        isAutomaticQuoteSubstitutionEnabled = false; isAutomaticDashSubstitutionEnabled = false; isAutomaticTextReplacementEnabled = false
        typingAttributes = Self.look
        setAccessibilityLabel(tr("听写文字"))
    }
    /// 换成组件给的文字，光标到末尾。正在组的词已经算在 `text` 里，先收掉，免得再写一遍。
    func replace(with text: String) {
        coordinator?.isReplacing = true
        defer { coordinator?.isReplacing = false }
        if hasMarkedText() { inputContext?.discardMarkedText(); unmarkText() }
        textStorage?.setAttributedString(NSAttributedString(string: text, attributes: Self.look))
        typingAttributes = Self.look
        undoManager?.removeAllActions(withTarget: textStorage as Any)
        setSelectedRange(NSRange(location: (text as NSString).length, length: 0))
        scrollRangeToVisible(selectedRange())
    }
    func height(for width: CGFloat) -> CGFloat {
        ceil(NSAttributedString(string: string + (string.isEmpty ? " " : ""), attributes: Self.look)
            .boundingRect(with: CGSize(width: width, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin, .usesFontLeading]).height)
    }
}
