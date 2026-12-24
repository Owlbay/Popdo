import AppKit
import Look
import Testing
import ToolkitTestSupport

@MainActor @Suite struct 占位字 {
    private nonisolated static let fields: [String: @MainActor () -> NSTextField] = [
        "面板的输入框": { let field = NSTextField(); field.isBordered = false; field.drawsBackground = false; field.font = .systemFont(ofSize: 22); field.cell?.isScrollable = true; return field },
        "查找框": { let field = NSSearchField(); field.controlSize = .large; return field },
    ]
    private func shown(_ field: NSTextField) -> Offscreen { .host(field, width: 190, height: 28) }

    @Test(arguments: fields.keys.sorted()) func 是主题的次要色_换了主题或换了字也是(name: String) {
        let field = Self.fields[name]!(), window = shown(field).window
        for text in ["应用、文件", "搜索"] {
            field.setPlaceholder(text)
            #expect(field.window === window && field.placeholderAttributedString?.string == text && placeholderFaults(field) == [])
        }
    }
    /// 除了颜色，画出来与系统的占位字逐像素相同，放不下的、有光标的也一样；旁白念的不变。
    @Test(arguments: fields.keys.sorted(), [false, true]) func 字号_位置_旁白与系统的一样(name: String, isFocused: Bool) {
        for text in ["搜索", String(repeating: "应用、", count: 20)] {
            func make(_ fill: (NSTextField) -> Void) -> (picture: Data, spoken: String?) {
                let field = Self.fields[name]!(); fill(field)
                let screen = shown(field)
                if isFocused { screen.window.makeFirstResponder(field) }
                return (screen.image().dataProvider!.data! as Data, field.cell?.accessibilityPlaceholderValue())
            }
            let system = make { $0.placeholderString = text }, ours = make { field in
                field.setPlaceholder(text)
                let recolored = NSMutableAttributedString(attributedString: field.placeholderAttributedString!)
                recolored.addAttribute(.foregroundColor, value: NSColor.placeholderTextColor, range: NSRange(location: 0, length: recolored.length))
                field.placeholderAttributedString = recolored
            }
            #expect(system.picture == ours.picture && system.spoken == text && ours.spoken == text, "\(text)")
        }
    }
}
