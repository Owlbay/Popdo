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
    @Test func 一项都没有也能带命令() throws {
        var byHand = 0
        let page = Offscreen.host(ChoiceMenu("模型", [ChoiceItem<String>](), selection: nil, placeholder: "选择模型", command: .init("手动填写…") { byHand += 1 }) { _ in Issue.record("没有可选的") }, width: 250)
        let button = try #require(button(in: page.view))
        #expect(button.titleOfSelectedItem == "选择模型" && button.itemArray.filter { !$0.isHidden }.map(\.title) == ["", "手动填写…"])
        button.selectItem(withTag: -2); button.sendAction(button.action, to: button.target)
        #expect(byHand == 1 && button.titleOfSelectedItem == "选择模型")
    }
    @Test func 选着的那一项不能选了_名称不发灰_重选不算_换走才选不了() throws {
        var chosen: [String] = []
        func menu(_ selection: String, isEnabled: Bool = false) -> ChoiceMenu<String> {
            ChoiceMenu("首选", [ChoiceItem("a", "系统"), ChoiceItem("b", "DeepL", symbol: "globe", note: "密钥无效", isEnabled: isEnabled), ChoiceItem("c", "谷歌", note: "已删除", isEnabled: false)], selection: selection) { chosen.append($0) }
        }
        for look in [NSAppearance.Name.aqua, .darkAqua] {
            func picture(_ isEnabled: Bool) -> CFData? { Offscreen.host(menu("b", isEnabled: isEnabled), width: 200, look).image().dataProvider?.data }
            #expect(picture(false) == picture(true), "\(look.rawValue)")
        }
        let host = NSHostingView(rootView: menu("b")), page = Offscreen.host(host, width: 200), button = try #require(button(in: page.view))
        func states() -> [Bool] { button.itemArray.filter { !$0.isHidden }.map(\.isEnabled) }
        #expect(states() == [true, true, false] && button.selectedItem?.badge?.stringValue == "密钥无效")
        button.sendAction(button.action, to: button.target)
        #expect(chosen.isEmpty && button.titleOfSelectedItem == "DeepL")
        host.rootView = menu("a"); page.layOut(width: 200)
        #expect(states() == [true, false, false] && button.titleOfSelectedItem == "系统")
        button.sendAction(button.action, to: button.target)
        #expect(chosen == ["a"])   // 能选的重选照旧交给使用方
    }
    @Test func 宽度只照选中的那一项_没选时写占位() throws {
        let items = [ChoiceItem("a", "系统", symbol: "display"), ChoiceItem("b", "名字很长很长很长的一个服务", symbol: "cube")]
        func host(_ selection: String?) -> Offscreen { Offscreen.host(ChoiceMenu("首选", items, selection: selection, placeholder: "选择模型") { _ in }.fixedSize()) }
        #expect(host("a").size.width + 100 < host("b").size.width)
        #expect(try #require(button(in: host(nil).view)).titleOfSelectedItem == "选择模型")
    }
}
