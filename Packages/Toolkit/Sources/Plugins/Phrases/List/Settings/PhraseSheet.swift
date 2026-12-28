import AppKit
import Look
import SwiftUI
import Words

/// 新建与编辑同一张表单。⌘⏎ 保存，回车在内容框里是换行。
struct PhraseSheet: View {
    let model: PhrasesSettingsModel
    @Bindable var draft: PhrasesSettingsModel.Draft
    @FocusState private var isTitleFocused: Bool
    @State private var isTextFocused = false

    var body: some View {
        FormSheet(draft.original == nil ? tr("新建短语") : tr("编辑短语"), width: 440) {
            Group {
                FieldRow(tr("标题"), failure: draft.titleExcess) {
                    TextField("", text: $draft.title, prompt: Text(tr("用内容第一行")).foregroundStyle(.quiet))
                        .themedField().focused($isTitleFocused).failedField(draft.titleExcess != nil)
                        .accessibilityLabel(tr("标题"))
                }
                FieldRow(tr("内容"), failure: draft.textExcess) {
                    PhraseTextEditor(text: $draft.text, isFocused: $isTextFocused, name: tr("内容"), cancel: cancel)
                        .frame(height: PhraseTextEditor.height)
                        .background(.page, in: .rect(cornerRadius: 7))
                        .overlay { RoundedRectangle(cornerRadius: 7).strokeBorder(.controlStrong).allowsHitTesting(false) }
                        .overlay {
                            if isTextFocused { RoundedRectangle(cornerRadius: 9).inset(by: -2).strokeBorder(Color(nsColor: .keyboardFocusIndicatorColor), lineWidth: 3).allowsHitTesting(false) }
                        }
                        .failedField(draft.textExcess != nil)
                }
            }
            .disabled(draft.isSaving)
            if let failure = draft.failure { FieldRow("") { FieldFailure(failure) } }
        } footer: {
            Spacer(minLength: 0)
            Button(tr("取消"), action: cancel).keyboardShortcut(.cancelAction)
            Button(tr("保存")) { Task { await model.save() } }
                .buttonStyle(.borderedProminent).keyboardShortcut(.return, modifiers: .command).disabled(!draft.canSave)
        }
        .background(.page)
        .interactiveDismissDisabled()   // Esc 走「取消」，改过的要先问
        .onAppear { isTitleFocused = true }
    }
    private func cancel() { Task { await model.cancel() } }
}

/// 多行的纯文本框。系统的 `TextEditor` 按 Tab 输入制表符，还会替换引号与破折号；短语要原样存。
struct PhraseTextEditor: NSViewRepresentable {
    @Binding var text: String
    @Binding var isFocused: Bool
    let name: String, cancel: () -> Void

    private static let font = NSFont.systemFont(ofSize: 13), inset: CGFloat = 6
    /// 6 行。
    static let height = ceil(NSLayoutManager().defaultLineHeight(for: font)) * 6 + inset * 2

    final class TextView: NSTextView {
        var onFocus: (Bool) -> Void = { _ in }
        override func becomeFirstResponder() -> Bool { let done = super.becomeFirstResponder(); if done { onFocus(true) }; return done }
        override func resignFirstResponder() -> Bool { let done = super.resignFirstResponder(); if done { onFocus(false) }; return done }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.drawsBackground = false; scroll.hasVerticalScroller = true; scroll.autohidesScrollers = true
        let view = TextView(frame: CGRect(x: 0, y: 0, width: 300, height: Self.height))
        view.isRichText = false; view.importsGraphics = false; view.allowsUndo = true
        view.isAutomaticQuoteSubstitutionEnabled = false; view.isAutomaticDashSubstitutionEnabled = false
        view.isAutomaticTextReplacementEnabled = false; view.isAutomaticSpellingCorrectionEnabled = false
        view.smartInsertDeleteEnabled = false
        view.font = Self.font; view.textColor = .labelColor; view.insertionPointColor = .labelColor
        view.drawsBackground = false; view.textContainerInset = NSSize(width: 2, height: Self.inset)
        view.isVerticallyResizable = true; view.autoresizingMask = [.width]
        view.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
        view.textContainer?.widthTracksTextView = true
        view.delegate = context.coordinator
        scroll.documentView = view
        return scroll
    }
    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let view = scroll.documentView as? TextView else { return }
        context.coordinator.parent = self
        // 排版途中不改状态。
        view.onFocus = { [isFocused = $isFocused] value in Task { isFocused.wrappedValue = value } }
        // 内容相同就不写回，免得打断输入法、挪走光标。
        if view.string != text { view.string = text }
        view.isEditable = context.environment.isEnabled
        view.setAccessibilityLabel(name)
    }

    @MainActor final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: PhraseTextEditor
        init(_ parent: PhraseTextEditor) { self.parent = parent }
        func textDidChange(_ notification: Notification) {
            if let view = notification.object as? NSTextView { parent.text = view.string }
        }
        /// Tab 换到下一个控件，不输入制表符；Esc 当取消。
        func textView(_ view: NSTextView, doCommandBy command: Selector) -> Bool {
            switch command {
            case #selector(NSResponder.insertTab(_:)): view.window?.selectNextKeyView(view)
            case #selector(NSResponder.insertBacktab(_:)): view.window?.selectPreviousKeyView(view)
            case #selector(NSResponder.cancelOperation(_:)): parent.cancel()
            default: return false
            }
            return true
        }
    }
}
