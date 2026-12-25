import AppKit
@testable import Look
import SwiftUI
import Testing
import ToolkitTestSupport

@MainActor @Suite struct 表单件 {
    @Test func 标签右对齐_格子从同一处开始_原因写在下面() throws {
        let page = Offscreen.host(FormSheet("DeepL") {
            FieldRow("密钥", failure: "不接受这个密钥", note: "说明") { Color.clear.frame(height: 28).accessibilityElement().accessibilityIdentifier("密钥") }
            FieldRow("应用密钥") { Color.clear.frame(height: 28).accessibilityElement().accessibilityIdentifier("应用密钥") }
        } footer: { Button("添加") {} })
        let first = try #require(page.find("密钥")).frame, second = try #require(page.find("应用密钥")).frame
        #expect(page.size.width == 350 && first.minX == 92 && first.maxX == 330 && second.minX == first.minX && second.minY > first.maxY + 12)
        let texts = page.elements.compactMap { $0.value as? String ?? $0.label }
        #expect(texts.contains("不接受这个密钥") && !texts.contains("说明"))
    }

    /// 英文的「Application ID」比 60 宽。
    @Test func 标签列随同一张表单里最长的那个加宽() async throws {
        func row(_ label: String) -> some View { FieldRow(label) { Color.clear.frame(height: 28).accessibilityElement().accessibilityIdentifier(label) } }
        let page = Offscreen.host(FormSheet("DeepL") { row("Key"); row("Application ID") } footer: { EmptyView() })
        let width = ceil(("Application ID" as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 13)]).width)
        #expect(await eventually { page.find("Key")?.frame.minX == 32 + width && page.find("Application ID")?.frame.minX == 32 + width })
        #expect(width > 60 && page.find("Key")?.frame.maxX == 330)
    }

    private func button(in view: NSView) -> ChoiceButton? { view as? ChoiceButton ?? view.subviews.lazy.compactMap { button(in: $0) }.first }
    @Test func 不能选的灰显_右侧写原因_没采纳就回到原来那项() throws {
        var chosen: [String] = [], byHand = 0
        let items = [ChoiceItem("a", "demo-vision-7b", note: "已验证"), ChoiceItem("b", "demo-text-3b", note: "不收图片", isEnabled: false), ChoiceItem("c", "demo-vision-7b", symbol: "cube")]
        let page = Offscreen.host(ChoiceMenu("模型", items, selection: "a", command: .init("手动填写…") { byHand += 1 }) { chosen.append($0) }, width: 250)
        let button = try #require(button(in: page.view)), rows = button.itemArray.filter { !$0.isHidden }
        #expect(rows.map(\.title) == ["demo-vision-7b", "demo-text-3b", "demo-vision-7b", "", "手动填写…"])   // 同名的不合并
        #expect(rows.prefix(3).map { $0.badge?.stringValue } == ["已验证", "不收图片", nil] && rows.prefix(3).map(\.isEnabled) == [true, false, true])
        #expect(button.selectedTag() == 0 && button.accessibilityLabel() == "模型")
        button.selectItem(withTag: 2); button.sendAction(button.action, to: button.target)
        #expect(chosen == ["c"] && button.selectedTag() == 0)
        button.selectItem(withTag: -2); button.sendAction(button.action, to: button.target)
        #expect(byHand == 1 && chosen == ["c"] && button.selectedTag() == 0)
    }
    @Test func 宽度只照选中的那一项_没选时写占位() throws {
        let items = [ChoiceItem("a", "系统", symbol: "display"), ChoiceItem("b", "名字很长很长很长的一个服务", symbol: "cube")]
        func host(_ selection: String?) -> Offscreen { Offscreen.host(ChoiceMenu("首选", items, selection: selection, placeholder: "选择模型") { _ in }.fixedSize()) }
        #expect(host("a").size.width + 100 < host("b").size.width)
        #expect(try #require(button(in: host(nil).view)).titleOfSelectedItem == "选择模型")
    }
}
