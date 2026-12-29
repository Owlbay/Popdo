import AppKit
@testable import Look
import SwiftUI
import Testing
import ToolkitTestSupport

@MainActor @Suite struct 设置里的共用件 {
    private struct Anchor: View {
        @Environment(\.revealAnchor) var anchor
        var body: some View { Text(anchor ?? "没有").accessibilityIdentifier("anchor") }
    }

    @Test func 键帽向宿主取_没有宿主时是空键帽() {
        #expect(Offscreen.host(ShortcutCap(action: "speech.dictate")).size == CGSize(width: 34, height: 22))
        let page = Offscreen.host(ShortcutCap(action: "speech.dictate").environment(\.shortcutCap) { AnyView(KeyCap($0).accessibilityIdentifier("cap")) })
        #expect(page.elements.contains { $0.value as? String == "speech.dictate" || $0.label == "speech.dictate" })
    }
    @Test func 页内锚点可读() throws {
        func text(_ view: some View) throws -> String? { let found = try #require(Offscreen.host(view).find("anchor")); return found.value as? String ?? found.label }
        #expect(try text(Anchor()) == "没有")
        #expect(try text(Anchor().environment(\.revealAnchor, "languages")) == "languages")
    }
    @Test func 标题行右侧的加号_不占别的高度以外的地方() throws {
        var added = 0
        let row = SettingsRow(.item, "合同", minHeight: 50) { StatusMark(.normal, "今天 9:20") }
        let page = Offscreen.host(CardGroup("目录") { row } accessory: { CardGroupAddButton("添加目录") { added += 1 }.accessibilityIdentifier("add") }, width: 588)
        #expect(page.size == CGSize(width: 588, height: 22 + 6 + 50))
        let add = try #require(page.find("add"))
        #expect(add.label == "添加目录" && add.role == .button && add.frame == CGRect(x: 588 - 2 - 26, y: 0, width: 26, height: 22))
        add.press(); #expect(added == 1)
        #expect(Offscreen.host(CardGroup("目录") { row }, width: 588).size.height < page.size.height)
    }
    @Test func 恢复按钮与加号一样大_排在它左边() throws {
        var restored = 0
        let page = Offscreen.host(CardGroup("目录") { SettingsRow(.item, "合同") { EmptyView() } } accessory: { CardGroupRestoreButton { restored += 1 }; CardGroupAddButton("添加目录") {} }, width: 588)
        let restore = try #require(page.labeled("恢复默认…"))
        #expect(restore.role == .button && restore.frame == CGRect(x: 588 - 2 - 26 - 8 - 26, y: 0, width: 26, height: 22))
        restore.press(); #expect(restored == 1)
    }
    @Test func 状态标记的旁白与颜色() {
        for (kind, text, spoken) in [(StatusMark.Kind.normal, "今天 9:20", "今天 9:20"), (.warning, "磁盘未连接", "磁盘未连接"), (.failure, "有文件夹读不了", "有文件夹读不了"), (.busy, "", "进行中"), (.busy, "正在核对改动", "正在核对改动")] {
            #expect(Offscreen.host(StatusMark(kind, text)).elements.contains { $0.label == spoken }, "\(kind)")
        }
        #expect(Offscreen.host(StatusMark(.busy)).size.width == 16)
        /// 画出来的字里最红与最绿差多少：橙与红都偏红，灰字没有色差。
        func tint(_ kind: StatusMark.Kind) -> CGFloat {
            let rep = NSBitmapImageRep(cgImage: Offscreen.host(StatusMark(kind, "磁盘未连接")).image(on: .white))
            return (0..<rep.pixelsWide).flatMap { x in (0..<rep.pixelsHigh).map { rep.colorAt(x: x, y: $0)! } }.map { $0.redComponent - $0.greenComponent }.max()!
        }
        #expect(tint(.normal) < 0.05 && tint(.warning) > 0.15 && tint(.failure) > tint(.warning))
    }
}

@MainActor @Suite struct 不上屏排版 {
    private struct Page: View {
        @State var count = 0
        let appeared: () -> Void
        var body: some View {
            VStack(spacing: 10) {
                Text("点了 \(count) 次").accessibilityIdentifier("count")
                Button("加一") { count += 1 }.accessibilityIdentifier("add")
                Button("停用的") {}.disabled(true).accessibilityIdentifier("off")
            }.padding(20).onAppear(perform: appeared)
        }
    }
    /// 屏幕上没有多出窗口。
    @Test func 从不显示窗口() {
        _ = NSApplication.shared
        func shown() -> Set<ObjectIdentifier> { Set(NSApp.windows.filter(\.isVisible).map(ObjectIdentifier.init)) }
        let before = shown(), page = Offscreen.host(Page {}, width: 300)
        _ = page.elements; _ = page.image()
        #expect(!page.window.isVisible && shown().isSubset(of: before))
    }
    @Test func 按标识找到控件_点得动_看得到变化() async throws {
        let page = Offscreen.host(Page {}, width: 300, height: 200)
        #expect(page.size == CGSize(width: 300, height: 200))
        let add = try #require(page.find("add"))
        #expect(add.label == "加一" && add.isEnabled && page.find("off")?.isEnabled == false && page.find("没有这个") == nil)
        #expect(CGRect(origin: .zero, size: page.size).contains(add.frame) && add.frame.minY > page.find("count")!.frame.minY)
        add.press()
        #expect(await eventually { let count = page.find("count"); return (count?.value as? String ?? count?.label) == "点了 1 次" })
    }
    @Test func 从不显示也会触发出现() async {
        var count = 0
        let page = Offscreen.host(Page { count += 1 })
        #expect(await eventually { count == 1 })
        _ = page
    }
    @Test func 深浅两种出图_尺寸是两倍() {
        for (name, isDark) in [(NSAppearance.Name.aqua, false), (.darkAqua, true)] {
            let image = Offscreen.host(Page {}, width: 100, height: 60, name).image()
            #expect(image.width == 200 && image.height == 120 && (TestImage.pixel(image, 1, 1)[0] < 128) == isDark)
        }
    }
}
