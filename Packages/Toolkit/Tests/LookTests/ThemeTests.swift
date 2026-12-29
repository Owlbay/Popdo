import AppKit
@_spi(Appearance) @testable import Look
import SwiftUI
import Testing
@_spi(Appearance) import ToolkitTestSupport

private let looks: [NSAppearance.Name] = [.aqua, .darkAqua]
extension NSAppearance.Name { fileprivate var isDark: Bool { self == .darkAqua } }

/// 在某种外观下的红绿蓝与透明度，各 0 到 1。
@MainActor private func parts(_ color: NSColor, _ look: NSAppearance.Name) -> [CGFloat] {
    var parts: [CGFloat] = []
    NSAppearance(named: look)!.performAsCurrentDrawingAppearance {
        let c = color.usingColorSpace(.sRGB)!
        parts = [c.redComponent, c.greenComponent, c.blueComponent, c.alphaComponent]
    }
    return parts
}
private func number(_ parts: [CGFloat]) -> UInt32 { parts.prefix(3).reduce(0) { $0 << 8 | UInt32(($1 * 255).rounded()) } }

@MainActor @Suite struct 主题数据 {
    /// 每个用途名的两种写法，次序同规格第 3 节的表。
    private static var names: [(name: String, appKit: NSColor, swiftUI: Color)] {
        [("page", .page, .page), ("sidebar", .sidebar, .sidebar), ("topBar", .topBar, .topBar), ("card", .card, .card), ("stage", .stage, .stage), ("control", .control, .control),
         ("controlStrong", .controlStrong, .controlStrong), ("segment", .segment, .segment), ("plate", .plate, .plate), ("warningFill", .warningFill, .warningFill),
         ("quiet", .quiet, .quiet), ("warning", .warning, .warning), ("failure", .failure, .failure), ("success", .success, .success)]
    }

    @Test func 编号不重复() {
        #expect(Set(Theme.all.map(\.id)).count == Theme.all.count && Theme.all.allSatisfy { !$0.id.isEmpty && !$0.name.isEmpty })
        #expect(Theme.all.prefix(3).map(\.id) == ["default", "warm", "cool"] && Theme.all.prefix(3).map(\.name) == ["默认", "暖色", "冷色"])
    }
    /// 规格的表原样抄在这里，默认主题要与画板逐项相等。
    @Test func 默认主题的28个数值() {
        let light: [UInt32] = [0xFFFFFF, 0xF2F2F0, 0xFAFAF9, 0xF6F6F4, 0xE9E9E7, 0xECECEA, 0xDCDCDA, 0xFFFFFF, 0xF8F8F7, 0xFFF3DC, 0x66666B, 0x9A5B00, 0xC4281C, 0x1A7F42]
        let dark: [UInt32] = [0x1F1F21, 0x29292B, 0x262628, 0x28282A, 0x151517, 0x39393C, 0x4A4A4E, 0x55555A, 0x2C2C2F, 0x3A2E17, 0xA9A9AF, 0xF2B04A, 0xFF7A6E, 0x4CC77A]
        themed {
            #expect(Self.names.count == 14)
            for (index, one) in Self.names.enumerated() {
                #expect(number(parts(one.appKit, .aqua)) == light[index] && number(parts(one.appKit, .darkAqua)) == dark[index], "\(one.name)")
            }
        }
    }
    @Test func 每套主题里两种写法都是同一个颜色() {
        for theme in Theme.all { for isStrong in [false, true] {
            themed(theme, increasesContrast: isStrong) {
                for one in Self.names { for look in looks { #expect(parts(one.appKit, look) == parts(NSColor(one.swiftUI), look), "\(theme.name) \(one.name)") } }
            }
        } }
    }
    @Test func 浮条底平时略透_两个开关打开时不透明() {
        func alpha() -> [CGFloat] { looks.map { (parts(.plate, $0)[3] * 100).rounded() / 100 } }
        #expect(themed { alpha() } == [0.96, 0.97] && themed(increasesContrast: true) { alpha() } == [1, 1] && themed(reducesTransparency: true) { alpha() } == [1, 1])
    }
    @Test func 固定色不随主题与外观变() {
        let fixed: [(NSColor, Color, UInt32, CGFloat)] = [(.brandYellow, .brandYellow, 0xFFB51F, 1), (.brandInk, .brandInk, 0x1B1A17, 1), (.brandOutline, .brandOutline, 0x1B1A17, 0.55),
                                                          (.captureDim, .captureDim, 0x0C0E12, 0.5), (.recordingRed, .recordingRed, 0xC4281C, 1)]
        for theme in Theme.all { themed(theme, increasesContrast: true) {
            for (appKit, swiftUI, hex, alpha) in fixed { for look in looks { for found in [parts(appKit, look), parts(NSColor(swiftUI), look)] {
                #expect(number(found) == hex && abs(found[3] - alpha) < 0.001)
            } } }
        } }
    }
    /// 画的时候在哪个线程由 AppKit 定。
    @Test func 边换边在别的线程读() {
        let readers = DispatchGroup(), whites: Set<UInt32> = [0xFFFFFF, 0xFFFBF2]
        themed {
            for _ in 0..<4 { DispatchQueue.global().async(group: readers) {
                for _ in 0..<500 { #expect(whites.contains(LookState.current.theme.light.page.hex)); _ = NSColor.page.cgColor; _ = Color.page }
            } }
            for step in 0..<200 { themed(Theme.all[step % 2]) {} }
            readers.wait()
        }
    }
}

@MainActor @Suite struct 主题对比度 {
    /// 按 WCAG 2。
    private static func luminance(_ parts: [CGFloat]) -> CGFloat {
        let line = parts.prefix(3).map { $0 <= 0.04045 ? $0 / 12.92 : pow(($0 + 0.055) / 1.055, 2.4) }
        return 0.2126 * line[0] + 0.7152 * line[1] + 0.0722 * line[2]
    }
    /// 字可以是半透明的，先叠到底上。
    private static func contrast(_ text: [CGFloat], on base: [CGFloat]) -> CGFloat {
        let pair = [luminance(zip(text, base).map { $0 * text[3] + $1 * (1 - text[3]) }), luminance(base)].sorted()
        return (pair[1] + 0.05) / (pair[0] + 0.05)
    }
    private static let accents: [(String, NSColor)] = [("蓝", .systemBlue), ("紫", .systemPurple), ("粉", .systemPink), ("红", .systemRed), ("橙", .systemOrange), ("黄", .systemYellow), ("绿", .systemGreen), ("灰", .systemGray)]
    private static let trouble: [Hue] = [.warning, .failure, .success]

    /// 一份颜色里不够清楚的搭配，写明主题、浅深、底和字。规格第 5 节的几张表都在这里。
    private static func failures(of theme: Theme, _ look: NSAppearance.Name, isStrong: Bool) -> [String] {
        let state = LookState(theme: theme, increasesContrast: isStrong, reducesTransparency: false), least: CGFloat = isStrong ? 7 : 4.5
        func color(_ hue: Hue) -> [CGFloat] { parts(hue.rgb(state, isDark: look.isDark).nsColor, look) }   // 浮条底后面是什么算不了，按不透明算
        var found: [String] = []
        func check(_ text: [CGFloat], _ name: String, on base: [CGFloat], _ baseName: String, _ least: CGFloat) {
            let value = contrast(text, on: base)
            if value < least { found.append("\(theme.name) \(look.isDark ? "深" : "浅")\(isStrong ? " 增强对比度" : "")：\(baseName) 上的 \(name) 只有 \((value * 100).rounded(.down) / 100)，要 \(least)") }
        }
        let body = parts(.labelColor, look), most: [Hue] = [.page, .sidebar, .topBar, .card, .stage, .control, .plate, .warningFill]
        for base in most {
            check(body, "正文", on: color(base), base.rawValue, 7)
            check(color(.quiet), "quiet", on: color(base), base.rawValue, least)
            if base != .stage, base != .control { for text in trouble { check(color(text), text.rawValue, on: color(base), base.rawValue, least) } }
            if isStrong, base != .warningFill { check(color(.outline), "加强描边", on: color(base), base.rawValue, 3) }
        }
        for base in [Hue.controlStrong, .segment] { check(body, "正文", on: color(base), base.rawValue, 4.5) }
        check(body, "正文", on: themed(theme, increasesContrast: isStrong) { parts(NSColor(Color.idleSelection), look) }, "侧栏没有焦点的选中行", 4.5)
        // 选中的行直接量产品里的那块底，叠多少只在 `SelectedRowFill` 里写一处。
        func selected(_ fill: some View, _ name: String) {
            let base = themed(theme, increasesContrast: isStrong) { TestImage.pixel(Offscreen.host(fill, width: 24, height: 24, look).image(scale: 1), 12, 12).map { CGFloat($0) / 255 } }
            for text in [Hue.quiet, .warning, .failure] { check(color(text), text.rawValue, on: base, name, least) }
        }
        for (name, accent) in accents { selected(SelectedRowFill(isFocused: true).tint(Color(nsColor: accent)), "选中的行（\(name)）") }
        selected(SelectedRowFill(isFocused: false), "没有焦点的选中的行")
        return found
    }

    @Test func 每套主题_浅深_有无增强对比度() {
        for theme in Theme.all { for look in looks { for isStrong in [false, true] {
            let found = Self.failures(of: theme, look, isStrong: isStrong)
            #expect(found.isEmpty, "\(found.joined(separator: "\n"))")
        } } }
    }
    @Test func 改坏一个颜色就指出是哪一处() {
        var theme = Theme.all[1]
        theme.dark.failure = 0x40300F
        #expect(Self.failures(of: theme, .aqua, isStrong: false).isEmpty)
        let found = Self.failures(of: theme, .darkAqua, isStrong: false)
        #expect(found.contains { $0.hasPrefix("暖色 深：warningFill 上的 failure 只有 1") } && found.contains { $0.contains("选中的行（蓝） 上的 failure") } && found.allSatisfy { $0.contains("failure") })
    }
    /// 量到的底就是「页面底叠强调色」，不是别的什么。
    @Test func 选中的行叠了多少() {
        themed {
            for look in looks {
                let page = parts(.page, look), blue = parts(.systemBlue, look)
                let found = TestImage.pixel(Offscreen.host(SelectedRowFill(isFocused: true).tint(Color(nsColor: .systemBlue)), width: 24, height: 24, look).image(scale: 1), 12, 12)
                for index in 0..<3 { #expect(abs(CGFloat(found[index]) - 255 * (blue[index] * SelectedRowFill.accent + page[index] * (1 - SelectedRowFill.accent))) < 1.5) }
            }
        }
    }
}

@MainActor @Suite struct 换主题跟得上 {
    /// 名字要在 `body` 里取。直接写在 `NSHostingView(rootView:)` 里的不会跟着换。
    private struct Note: View { var body: some View { Text("一句话").foregroundStyle(.quiet).padding(20) } }
    /// 出了错的一行、一行说明与底部按钮。弹出菜单自己用系统的样子，放在它平时待的那一行里。
    private struct Form: View {
        var body: some View {
            FormSheet("添加服务") {
                FieldRow("名称", failure: "已经有同名的服务") { TextField("名称", text: .constant(""), prompt: Text("给它起个名字").foregroundStyle(.quiet)).labelsHidden().failedField(true) }
                FieldRow("类型", note: "以后不能改") { ChoiceMenu("类型", [ChoiceItem(1, "DeepL", symbol: "globe"), ChoiceItem(2, "谷歌", note: "已添加", isEnabled: false)], selection: 1) { _ in } }
            } footer: { Spacer(); Button("取消") {}; Button("完成") {} }
        }
    }
    /// 转圈每次停的格不一样，不放进来；它用的是系统颜色。
    private static let pieces: [(name: String, make: () -> NSView)] = [
        ("警告条", { hosted(WarningBar("截图需要「录屏」权限") { Button("去允许") {} }) }),
        ("键帽", { hosted(HStack { KeyCap("⌃⌘S"); EmptyKeyCap(); ShortcutCap(action: "a") }) }),
        ("卡片组", { hosted(CardGroup("图片") {
            SettingsRow(.component, "区域截图", symbol: "crop") { KeyCap("⌃⌘S") } detail: { Text("说明") }
            SettingsRow(.component, "窗口截图", symbol: "macwindow", isDimmed: true) { EmptyKeyCap() }
            SettingsRow(.action, "动作") { StatusMark(.normal, "今天 9:20") }
            SettingsRow(.shortcut, "快捷键", symbol: "crop") { StatusMark(.warning, "磁盘未连接") }
            SettingsRow(.item, "一项") { StatusMark(.failure, "读不了") }
        } accessory: { CardGroupAddButton("添加") {} }) }),
        ("选中的行", { hosted(HStack { ForEach([true, false], id: \.self) { SelectedRowFill(isFocused: $0) } }) }),
        ("输入行", { hosted(HStack { ConditionTag("合同", symbol: "folder") {}; ConditionTag("剪贴板历史", symbol: "clipboard"); ToggleTag("正文", isOn: true) {}; ToggleTag("正文", isOn: false) {} }) }),
        ("结果行", { hosted(VStack { ForEach(0..<3, id: \.self) { index in
            ResultRow(isSelected: index == 0, isDimmed: index == 2) {} run: {} content: { Image(systemName: "doc").rowDetail(); Text("报价单"); Text("说明").rowDetail(); RowTag("正文") }
        } }) }),
        ("预览栏", { hosted(PreviewPane(facts: [("大小", "3 KB"), ("时间", "今天")]) { Text("内容") }.frame(height: 120)) }),
        ("底栏", { hosted(PanelFooter(status: "正在查正文", hints: [KeyHint("⏎", "复制"), KeyHint("⌘K", "更多动作") {}])) }),
        ("浮条", {
            let on = FloatingBarButton("箭头", symbol: "arrow.up.right") {}, off = FloatingBarButton("保存", isPrimary: false) {}
            on.isOn = true; off.isEnabled = false
            return FloatingBar(FloatingBar.row([FloatingBarButton("画笔", symbol: "pencil.tip") {}, on, FloatingBarSeparator(), FloatingBarButton("取消", isPrimary: false) {}, off, FloatingBarButton("复制") {}]))
        }),
        ("画布上的底板", { sized(FloatingPlate(elevation: .canvas)) }),
        ("面板的底", { FloatingPanel(content: hosted(Note())).contentView! }),
        ("状态条_失败", { StatusStrip(.init(.failure, "没有保存", detail: "磁盘已满", buttons: [.init("关闭", isPrimary: false) {}, .init("重试") {}]), kind: .notice) }),
        ("状态条_完成", { StatusStrip(.init(.done, "已复制")) }),
        ("状态条_警告", { StatusStrip(.init(.warning, "窗口大小变了，已暂停", buttons: [.init("关闭", symbol: "xmark") {}])) }),
        ("表单", { hosted(Form()) }),
        ("按键方式", { hosted(TriggerPicker(action: "a", hold: "按住说话").environment(\.triggerPicker) { picker in
            AnyView(HStack { Text(picker.hold).foregroundStyle(.warning); Text(picker.press).foregroundStyle(.quiet) })
        }) }),
        // 框是系统的焦点色，衬着一个跟主题走的按钮。不用 `move(to:)`：开着「键盘导航」的电脑上它不画。
        ("焦点框", {
            let button = FloatingBarButton("保存", isPrimary: false) {}, ring = FocusRing()
            button.addSubview(ring); button.layoutSubtreeIfNeeded(); ring.frame = CGRect(origin: .zero, size: button.fittingSize).insetBy(dx: -3, dy: -3)
            let stack = NSStackView(views: [button]); stack.edgeInsets = NSEdgeInsets(top: 8, left: 8, bottom: 8, right: 8)
            return stack
        }),
        // 颜色存进属性、不再管它的写法，各插件的 AppKit 界面都是这样。
        ("滚动区与文字", {
            let scroll = NSScrollView(), text = NSTextView(), label = NSTextField(labelWithString: "说明"), icon = NSImageView(image: NSImage(systemSymbolName: "doc", accessibilityDescription: nil)!)
            scroll.backgroundColor = .page; scroll.documentView = text
            text.drawsBackground = false; text.string = "一段字"; text.textColor = .quiet; text.frame = CGRect(x: 0, y: 0, width: 200, height: 40)
            label.textColor = .failure; icon.contentTintColor = .warning
            let stack = NSStackView(views: [scroll, label, icon]); stack.orientation = .vertical
            _ = sized(scroll, 200)
            return stack
        }),
    ]
    private static func hosted(_ view: some View) -> NSView { NSHostingView(rootView: view.padding(10).frame(width: 520)) }
    private static func sized(_ view: NSView, _ width: CGFloat = 120) -> NSView {
        view.widthAnchor.constraint(equalToConstant: width).isActive = true
        view.heightAnchor.constraint(equalToConstant: 60).isActive = true
        return view
    }
    /// 浮条底板自己还看系统里真实的开关，这里关掉，免得结果随电脑的设置变。
    private static func blind(_ view: NSView) -> NSView {
        (view as? FloatingPlate)?.isSolid = false
        view.subviews.forEach { _ = blind($0) }
        return view
    }
    private func pixels(_ image: CGImage) -> Data { image.dataProvider!.data! as Data }

    /// 先按 `old` 建好、画过，再换到 `new`，要与直接按 `new` 建的一样。
    private func follows(_ old: LookState, _ new: LookState, _ note: String, changes: ((String) -> Bool)? = nil) {
        for (name, make) in Self.pieces { for look in looks {
            themed(old.theme, increasesContrast: old.increasesContrast, reducesTransparency: old.reducesTransparency) {
                let page = Offscreen.host(Self.blind(make()), look), before = pixels(page.image(on: .black))
                themed(new.theme, increasesContrast: new.increasesContrast, reducesTransparency: new.reducesTransparency) {
                    page.follow()
                    let after = pixels(page.image(on: .black)), fresh = pixels(Offscreen.host(Self.blind(make()), look).image(on: .black))
                    #expect(after == fresh, "\(note)：\(name) \(look.isDark ? "深" : "浅")没有跟上")
                    if let changes { #expect((after != before) == changes(name), "\(note)：\(name) \(look.isDark ? "深" : "浅")") }
                }
                page.follow()
                #expect(pixels(page.image(on: .black)) == before, "\(note)：\(name) \(look.isDark ? "深" : "浅")换不回来")
            }
        } }
    }
    private func look(_ theme: Theme, _ increasesContrast: Bool = false, _ reducesTransparency: Bool = false) -> LookState {
        LookState(theme: theme, increasesContrast: increasesContrast, reducesTransparency: reducesTransparency)
    }

    @Test func 换主题() {
        for (index, theme) in Theme.all.enumerated() { follows(look(theme), look(Theme.all[(index + 1) % Theme.all.count]), "\(theme.name)换到下一套", changes: index == 0 ? { _ in true } : nil) }
    }
    @Test func 开关增强对比度() { for theme in Theme.all { follows(look(theme), look(theme, true), theme.name) { $0 != "选中的行" } } }
    /// 只有浮条底受影响。
    @Test func 开关降低透明度() {
        let plates: Set = ["浮条", "画布上的底板", "面板的底", "状态条_失败", "状态条_完成", "状态条_警告"]
        for theme in Theme.all { follows(look(theme), look(theme, false, true), theme.name, changes: plates.contains) }
    }
    @Test func 窗口的底色跟着换() {
        themed {
            let page = Offscreen.host(NSView(), width: 40, height: 40)
            @MainActor func corner() -> [UInt8] { TestImage.pixel(Offscreen.image(of: page.view.superview!, on: .black), 4, 4) }
            page.window.backgroundColor = .page
            #expect(corner() == [255, 255, 255, 255])
            themed(Theme.all[1]) { page.follow(); #expect(corner() == [0xFF, 0xFB, 0xF2, 255]) }
        }
    }
    /// 规格第 5 节列的五样，每样量左边缘中间那一点。
    @Test func 增强对比度时加强描边_没打开时没有() {
        let framed: [(name: String, usual: NSColor?, make: () -> NSView)] = [
            ("卡片组", nil, { NSHostingView(rootView: CardGroup { Color.clear.frame(width: 60, height: 40) }) }),
            ("键帽", .controlStrong, { NSHostingView(rootView: KeyCap("⌃⌘S")) }),
            ("加号按钮", nil, { NSHostingView(rootView: CardGroupAddButton("添加") {}) }),
            ("恢复按钮", nil, { NSHostingView(rootView: CardGroupRestoreButton {}) }),
            ("次要按钮", nil, { FloatingBarButton("保存", isPrimary: false) {} }),
            ("浮条底板", nil, { Self.sized(FloatingPlate()) }),
        ]
        for (name, usual, make) in framed { for look in looks {
            func edge() -> (line: [UInt8], inside: [UInt8]) {
                let image = Offscreen.host(Self.blind(make()), look).image(on: .black), middle = image.height / 2
                return (TestImage.pixel(image, 1, middle), TestImage.pixel(image, 8, middle))
            }
            func bytes(_ color: NSColor) -> [UInt8] { parts(color, look).map { UInt8(($0 * 255).rounded()) } }
            let note = "\(name) \(look.isDark ? "深" : "浅")"
            themed {
                let (line, inside) = edge()
                #expect(line == usual.map(bytes) ?? inside, "平时：\(note)")
            }
            themed(increasesContrast: true) {
                let (line, inside) = edge()
                #expect(line == (look.isDark ? [0xA8, 0xA8, 0xAE, 255] : [0x6E, 0x6E, 0x73, 255]) && inside != line, "增强对比度：\(note)")
            }
        } }
    }
}
