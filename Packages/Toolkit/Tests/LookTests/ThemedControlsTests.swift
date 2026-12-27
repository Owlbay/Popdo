import AppKit
@_spi(Appearance) @testable import Look
import SwiftUI
import Testing
@_spi(Appearance) import ToolkitTestSupport

@MainActor @Suite struct 输入框跟主题 {
    private static let looks: [NSAppearance.Name] = [.aqua, .darkAqua], others = Theme.all.dropFirst()
    private struct Kind: CustomTestStringConvertible, Sendable {
        var text = "报价单", isSecret = false, isEnabled = true
        var testDescription: String { "\(text.prefix(4))\(isSecret ? " 密钥" : "")\(isEnabled ? "" : " 停用")" }
        static let all = [Kind(), Kind(text: ""), Kind(text: String(repeating: "应用、", count: 20)), Kind(isSecret: true), Kind(isEnabled: false)]
    }
    private struct Input: View {
        let kind: Kind, isThemed: Bool
        var body: some View {
            Group {
                if kind.isSecret { SecureField("名称", text: .constant(kind.text), prompt: hint) } else { TextField("名称", text: .constant(kind.text), prompt: hint) }
            }.modifier(Style(isThemed: isThemed)).labelsHidden().controlSize(.large).font(.system(size: 13)).frame(width: 130).accessibilityLabel("名称").disabled(!kind.isEnabled).padding(10).background(.page)
        }
        private var hint: Text { Text("可不填").foregroundStyle(.quiet) }
    }
    private struct Style: ViewModifier {
        let isThemed: Bool
        func body(content: Content) -> some View { if isThemed { content.themedField() } else { content.textFieldStyle(.roundedBorder) } }
    }
    private struct Search: NSViewRepresentable {
        var text = "abc", isThemed = true
        func makeNSView(context: Context) -> NSSearchField { let field = NSSearchField(); field.controlSize = .large; field.stringValue = text; field.setPlaceholder("动作或按键"); return field }
        func updateNSView(_ field: NSSearchField, context: Context) {}
    }
    private struct SearchPage: View {
        var text = "abc", isThemed = true
        var body: some View { Group { if isThemed { Search(text: text).themedSearchField() } else { Search(text: text, isThemed: false) } }.frame(width: 190, height: 28).padding(10).background(.page) }
    }

    private func bytes(_ color: NSColor, _ look: NSAppearance.Name) -> [UInt8] {
        var bytes: [UInt8] = []
        NSAppearance(named: look)!.performAsCurrentDrawingAppearance {
            let color = color.usingColorSpace(.sRGB)!
            bytes = [color.redComponent, color.greenComponent, color.blueComponent, 1].map { UInt8(($0 * 255).rounded()) }
        }
        return bytes
    }
    private func field(_ page: Offscreen) throws -> NSTextField {
        func find(_ view: NSView) -> NSTextField? { view as? NSTextField ?? view.subviews.lazy.compactMap(find).first }
        return try #require(find(page.view))
    }
    /// 字画在哪里。
    private func place(_ page: Offscreen) throws -> CGRect { let field = try field(page); return page.view.convert(field.cell!.drawingRect(forBounds: field.bounds), from: field) }
    /// 从框外 2 点到框里 1 点，每边正中取一条，两倍图上六个像素；都一样时只有一条。两头是半圆的，左右是弧，不取。
    private func edges(_ image: CGImage, at box: CGRect, isRound: Bool = false) -> Set<[[UInt8]]> {
        let left = Int(box.minX), right = Int(box.maxX) - 1, top = Int(box.minY), bottom = Int(box.maxY) - 1, x = Int(box.midX), y = Int(box.midY), steps = -4..<2
        let level = [steps.map { TestImage.pixel(image, x, top + $0) }, steps.map { TestImage.pixel(image, x, bottom - $0) }]
        return Set(isRound ? level : level + [steps.map { TestImage.pixel(image, left + $0, y) }, steps.map { TestImage.pixel(image, right - $0, y) }])
    }
    /// 该是这样：页面底、1 点细边、控件底。
    private func rim(_ isStrong: Bool, _ look: NSAppearance.Name) -> Set<[[UInt8]]> { [[.page, .page, isStrong ? .strongOutline : .controlStrong, isStrong ? .strongOutline : .controlStrong, .control, .control].map { bytes($0, look) }] }
    /// 系统画的底上每次有几点差 1 级，不算不同。
    private func isSame(_ a: CGImage, _ b: CGImage) -> Bool {
        let a = a.dataProvider!.data! as Data, b = b.dataProvider!.data! as Data
        return a.count == b.count && zip(a, b).allSatisfy { abs(Int($0) - Int($1)) <= 1 }
    }

    @Test(arguments: Kind.all) private func 默认主题与系统的逐像素相同(_ kind: Kind) {
        for look in Self.looks { for isStrong in [false, true] { themed(increasesContrast: isStrong) {
            #expect(isSame(Offscreen.host(Input(kind: kind, isThemed: true), look).image(), Offscreen.host(Input(kind: kind, isThemed: false), look).image()), "\(look.rawValue) \(isStrong)")
        } } }
    }
    @Test(arguments: ["", "abc"]) func 默认主题的查找框与系统的逐像素相同(_ text: String) {
        for look in Self.looks { for isStrong in [false, true] { themed(increasesContrast: isStrong) {
            #expect(isSame(Offscreen.host(SearchPage(text: text), look).image(), Offscreen.host(SearchPage(text: text, isThemed: false), look).image()), "\(look.rawValue) \(isStrong)")
        } } }
    }
    @Test(arguments: Kind.all) private func 其余主题只换底与边_大小与字的位置不变(_ kind: Kind) throws {
        for theme in Self.others { for look in Self.looks { for isStrong in [false, true] { try themed(theme, increasesContrast: isStrong) {
            let note = "\(theme.id) \(look.rawValue) \(isStrong)", ours = Offscreen.host(Input(kind: kind, isThemed: true), look), system = Offscreen.host(Input(kind: kind, isThemed: false), look)
            let mine = try field(ours), theirs = try field(system), places = try (place(ours), place(system))
            #expect(ours.size == system.size && places.0 == places.1 && mine.font == theirs.font && mine.isEnabled == kind.isEnabled, "\(note)：\(places)")
            #expect(ours.labels == system.labels && ours.labels.contains("名称"), "\(note)：\(ours.labels)")
            let image = ours.image()
            // 框从 (10, 10) 起，两倍图。系统的细边在框外 1 点，正好换成主题的，不能再露出来。
            #expect(edges(image, at: CGRect(x: 20, y: 20, width: image.width - 40, height: image.height - 40)) == rim(isStrong, look), "\(note)")
        } } } }
    }
    @Test(arguments: ["", "abc"]) func 其余主题的查找框只换底与边_图标与字的位置不变(_ text: String) throws {
        for theme in Self.others { for look in Self.looks { for isStrong in [false, true] { try themed(theme, increasesContrast: isStrong) {
            let note = "\(theme.id) \(look.rawValue) \(isStrong)", ours = Offscreen.host(SearchPage(text: text), look), system = Offscreen.host(SearchPage(text: text, isThemed: false), look)
            let mine = try #require(try field(ours) as? NSSearchField), theirs = try #require(try field(system) as? NSSearchField)
            #expect(ours.size == system.size && mine.frame.size == theirs.frame.size && mine.searchTextBounds == theirs.searchTextBounds && mine.searchButtonBounds == theirs.searchButtonBounds
                && mine.cancelButtonBounds == theirs.cancelButtonBounds && ours.labels == system.labels, "\(note)")
            let image = ours.image(), top = Int(ours.view.convert(mine.bounds, from: mine).minY * 2)
            #expect(edges(image, at: CGRect(x: 20, y: top, width: image.width - 40, height: Int(mine.frame.height * 2)), isRound: true) == rim(isStrong, look), "\(note)")
        } } } }
    }

    @Test func 换主题与开关增强对比度当场跟上() {
        let states = Theme.all.flatMap { theme in [false, true].map { LookState(theme: theme, increasesContrast: $0, reducesTransparency: false) } }
        for (name, make) in [("输入框", { Offscreen.host(Input(kind: Kind(), isThemed: true), $0) }), ("查找框", { Offscreen.host(SearchPage(), $0) })] as [(String, (NSAppearance.Name) -> Offscreen)] {
            for look in Self.looks { themed {
                let page = make(look)
                _ = page.image()
                for state in states.reversed() + states { themed(state.theme, increasesContrast: state.increasesContrast) {
                    page.follow()
                    RunLoop.current.run(until: .now + 0.03)
                    #expect(isSame(page.image(), make(look).image()), "\(name) \(look.rawValue) \(state.theme.id) \(state.increasesContrast)")
                } }
            } }
        }
    }

    // MARK: 焦点

    /// 换样子不重建输入框：重建会断掉正在输入的，失去焦点还会把没写完的存下去。
    @Test func 换主题时正在输入的不断() throws {
        for (name, page) in [("输入框", Offscreen.host(Input(kind: Kind(), isThemed: true))), ("查找框", Offscreen.host(SearchPage()))] {
            let field = try field(page)
            page.window.makeFirstResponder(field)
            field.currentEditor()?.selectedRange = NSRange(location: 1, length: 1)
            for theme in Array(Theme.all.reversed()) + Theme.all { try themed(theme) {
                page.follow(); RunLoop.current.run(until: .now + 0.03)
                let now = try self.field(page)
                #expect(now === field && field.currentEditor()?.selectedRange == NSRange(location: 1, length: 1) && field.stringValue == (name == "查找框" ? "abc" : "报价单"), "\(name) \(theme.id)")
            } }
        }
    }
    @Test func 查找框有焦点时画环_窗口不在前面时收起_默认主题由系统画() throws {
        for (theme, isActive, expected) in [(Theme.all[1], true, true), (Theme.all[1], false, false), (Theme.all[0], true, false)] { try themed(theme) {
            let page = Offscreen.host(SearchPage().environment(\.appearsActive, isActive)), field = try field(page), top = Int(page.view.convert(field.bounds, from: field).minY * 2)
            /// 框上面外 2 点处，环在那里。
            @MainActor func hasRing() -> Bool { let image = page.image(); return TestImage.pixel(image, 200, top - 4) != TestImage.pixel(image, 200, 2) }
            #expect(!hasRing())
            page.window.makeFirstResponder(field); RunLoop.current.run(until: .now + 0.1)
            #expect(field.currentEditor() != nil && hasRing() == expected, "\(theme.id) \(isActive)")
            page.window.makeFirstResponder(nil); RunLoop.current.run(until: .now + 0.1)
            #expect(!hasRing())
        } }
    }
}

@MainActor @Suite struct 没有焦点的选中底 {
    @Test func 默认主题是系统的_其余的跟主题_看得出选中() {
        func luminance(_ parts: [CGFloat]) -> CGFloat {
            let line = parts.map { $0 <= 0.04045 ? $0 / 12.92 : pow(($0 + 0.055) / 1.055, 2.4) }
            return 0.2126 * line[0] + 0.7152 * line[1] + 0.0722 * line[2]
        }
        for theme in Theme.all { for look in [NSAppearance.Name.aqua, .darkAqua] { themed(theme) { NSAppearance(named: look)!.performAsCurrentDrawingAppearance {
            func parts(_ color: NSColor) -> [CGFloat] { let color = color.usingColorSpace(.sRGB)!; return [color.redComponent, color.greenComponent, color.blueComponent] }
            let fill = parts(NSColor(Color.idleSelection)), sides = [luminance(fill), luminance(parts(.sidebar))].sorted()
            #expect(fill == parts(theme.id == "default" ? .unemphasizedSelectedContentBackgroundColor : .controlStrong), "\(theme.id) \(look.rawValue)")
            #expect((sides[1] + 0.05) / (sides[0] + 0.05) > 1.2, "\(theme.id) \(look.rawValue)：与侧栏底分不开")
        } } } }
    }
}
