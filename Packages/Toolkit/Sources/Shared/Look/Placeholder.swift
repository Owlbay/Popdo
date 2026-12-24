import AppKit

extension NSTextField {
    /// 占位字，用 `quiet`：系统的占位色不随主题变。字号跟着输入框，所以要先设好 `font` 再叫它；字没变就什么也不做。
    public func setPlaceholder(_ text: String) {
        guard placeholderAttributedString?.string != text else { return }
        let line = NSMutableParagraphStyle()
        line.lineBreakMode = .byClipping   // 默认会折行，放不下时最后一个字整个不见
        placeholderAttributedString = NSAttributedString(string: text, attributes: [.font: font ?? .systemFont(ofSize: NSFont.systemFontSize), .foregroundColor: NSColor.quiet, .paragraphStyle: line])
    }
}
