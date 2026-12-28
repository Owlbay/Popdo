import AppKit
@testable import Look
import SwiftUI
import Testing
import ToolkitTestSupport

@MainActor @Suite struct 搜索与剪贴板共用件 {
    @Test func 标签的叉去掉它_范围名没有叉() throws {
        var removed = 0
        let tag = Offscreen.host(ConditionTag("合同", symbol: "folder") { removed += 1 }), scope = Offscreen.host(ConditionTag("剪贴板历史", symbol: "clipboard"))
        #expect(tag.size.height == 26 && scope.size.height == 28)
        try #require(tag.elements.first { $0.label == "去掉「合同」" }).press()
        #expect(removed == 1 && !scope.elements.contains { $0.label?.hasPrefix("去掉") == true })
        #expect(Offscreen.host(ConditionTag(String(repeating: "长", count: 80), symbol: "folder") {}, width: 200).size == CGSize(width: 200, height: 26))   // 放不下就截短
    }
    @Test func 路径放不下时先收中间_首尾留着_各段回到自己那一层() throws {
        var went: [Int] = [], left = 0
        func path(_ titles: [String], _ width: CGFloat? = nil) -> Offscreen { Offscreen.host(PathTag(titles, symbol: "folder") { went.append($0) } leave: { left += 1 }, width: width) }
        func back(_ shown: Offscreen) -> [String] { shown.elements.compactMap(\.label).filter { $0.hasPrefix("回到「") } }
        let titles = ["个人", "工作", "项目", "合同"], full = path(titles)
        #expect(full.size.height == 26 && back(full) == ["回到「个人」", "回到「工作」", "回到「项目」"])
        for element in full.elements where element.label?.hasPrefix("回到") == true { element.press() }
        #expect(went == [0, 1, 2] && left == 1)
        let narrow = path(titles, full.size.width - 10), narrowest = path(titles, full.size.width - 50)
        #expect(back(narrow) == ["回到「个人」", "回到「项目」"] && back(narrowest) == ["回到「个人」"])
        narrow.elements.first { $0.label == "回到「项目」" }?.press(); #expect(went.last == 2)
        let least = path(titles, 100); #expect(back(least).isEmpty && least.labeled("回到进入前的搜索") != nil)   // 连首尾都认不出时只写「合同」
        #expect(path(["个人", String(repeating: "长", count: 80)], 200).size == CGSize(width: 200, height: 26) && back(path(["磁盘"])).isEmpty)
    }
    @Test func 模式点了就回调_选中的标着_每个都带同一句悬停文字() throws {
        var chosen = 0
        let tabs = Offscreen.host(CategoryTabs([(0, "全部"), (1, "应用")], selection: 0, help: "Tab 换模式") { chosen = $0 })
        try #require(tabs.labeled("应用")).press(); #expect(chosen == 1)
        #expect(tabs.labeled("模式") != nil && selected(tabs.view) == ["全部"])
        #expect(helps(tabs.view) == ["Tab 换模式", "Tab 换模式"] && tabs.size.height == 24)
    }
    @Test func 模式放不下时只留选中的那一个_念作模式加名称() throws {
        let items = [(0, "全部"), (1, "应用"), (2, "文件"), (3, "文件夹"), (4, "命令")]
        func tabs(_ width: CGFloat? = nil) -> Offscreen { Offscreen.host(CategoryTabs(items, selection: 1, help: "Tab 换模式") { _ in }, width: width) }
        let full = tabs(), one = tabs(full.size.width - 1)
        #expect(full.labeled("文件夹") != nil && full.labels.filter { $0 == "模式" }.count == 1)
        #expect(!one.labels.contains { ["全部", "文件", "文件夹", "命令"].contains($0) })
        #expect(one.labels.filter { $0 == "模式" }.count == 1 && one.labeled("模式")?.value as? String == "应用")
    }
    /// 标成了选中的几个，旁白会念「已选中」。
    private func selected(_ node: NSObject) -> [String] {
        func read(_ name: String) -> Any? { node.responds(to: Selector(name)) ? node.perform(Selector(name))?.takeUnretainedValue() : nil }
        let isOn = node.responds(to: Selector(("isAccessibilitySelected"))) && node.value(forKey: "accessibilitySelected") as? Bool == true
        return (isOn ? [read("accessibilityLabel") as? String].compactMap(\.self) : []) + (read("accessibilityChildren") as? [NSObject] ?? []).flatMap(selected)
    }
    private func helps(_ node: NSObject) -> [String] {
        func read(_ name: String) -> Any? { node.responds(to: Selector(name)) ? node.perform(Selector(name))?.takeUnretainedValue() : nil }
        return [read("accessibilityHelp") as? String].compactMap(\.self).filter { !$0.isEmpty } + (read("accessibilityChildren") as? [NSObject] ?? []).flatMap(helps)
    }
    @Test func 开关点了就回调_开着多一个勾() throws {
        var toggled = 0
        let off = Offscreen.host(ToggleTag("正文", isOn: false) { toggled += 1 }), on = Offscreen.host(ToggleTag("正文", isOn: true) {})
        try #require(off.elements.first { $0.label == "正文" }).press()
        #expect(toggled == 1 && off.size.height == 26 && on.size.width > off.size.width)
    }
    @Test func 行与底栏的尺寸由参数定_提示给了动作才能点() throws {
        func row(_ height: CGFloat) -> CGSize { Offscreen.host(ResultRow(isSelected: true, height: height) {} run: {} content: { Text("报价单"); RowTag("正文") }, width: 664).size }
        #expect(row(44) == CGSize(width: 664, height: 44) && row(28).height == 28 && Offscreen.host(RowTag("正文")).size.height == 20)
        var opened = 0
        let footer = Offscreen.host(PanelFooter(status: "正在查正文", hints: [KeyHint("⏎", "复制"), KeyHint("⌘K", "更多动作") { opened += 1 }]), width: 680)
        try #require(footer.elements.first { $0.label == "更多动作" }).press()
        #expect(opened == 1 && footer.size == CGSize(width: 680, height: PanelFooter.height))
        var undone = 0
        let done = Offscreen.host(PanelFooter(status: "已移到废纸篓", button: .init("撤销", isAccent: true) { undone += 1 }, hints: []), width: 680)
        try #require(done.elements.first { $0.label == "撤销" }).press()
        #expect(undone == 1 && done.size == footer.size)
    }
}
