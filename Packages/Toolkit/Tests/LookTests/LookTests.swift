import AppKit
@_spi(Appearance) @testable import Look
import SwiftUI
import Testing
@_spi(Appearance) import ToolkitTestSupport

@MainActor private func appearance(_ name: NSAppearance.Name) -> NSAppearance { NSAppearance(named: name)! }
/// 某种外观下的 RRGGBB。
@MainActor private func hex(_ color: NSColor, _ name: NSAppearance.Name) -> UInt32 {
    var value: UInt32 = 0
    appearance(name).performAsCurrentDrawingAppearance {
        let c = color.usingColorSpace(.sRGB)!
        value = [c.redComponent, c.greenComponent, c.blueComponent].reduce(0) { $0 << 8 | UInt32(($1 * 255).rounded()) }
    }
    return value
}

@MainActor @Suite struct 外观颜色 {
    @Test func 深浅两套取值() {
        let expected: [(NSColor, UInt32, UInt32)] = [
            (.brandYellow, 0xFFB51F, 0xFFB51F), (.brandInk, 0x1B1A17, 0x1B1A17),
            (.warning, 0x9A5B00, 0xF2B04A), (.failure, 0xC4281C, 0xFF7A6E), (.warningFill, 0xFFF3DC, 0x3A2E17), (.success, 0x1A7F42, 0x4CC77A),
        ]
        themed {
            for (color, light, dark) in expected {
                #expect(hex(color, .aqua) == light)
                #expect(hex(color, .darkAqua) == dark)
                #expect(hex(color, .accessibilityHighContrastAqua) == light)
                #expect(hex(color, .accessibilityHighContrastDarkAqua) == dark)
            }
        }
    }
    @Test func 两种写法是同一个颜色() {
        for (swift, appKit) in [(Color.brandYellow, NSColor.brandYellow), (.brandInk, .brandInk), (.warning, .warning), (.warningFill, .warningFill), (.failure, .failure), (.success, .success)] {
            for name in [NSAppearance.Name.aqua, .darkAqua] { #expect(hex(NSColor(swift), name) == hex(appKit, name)) }
        }
    }
}

@MainActor @Suite struct 品牌图形 {
    /// 按 2 倍画出来再取色，坐标是 24 格画布上的。
    private func at(_ image: NSImage, _ x: CGFloat, _ y: CGFloat) -> [UInt8] {
        let pixels = Int(image.size.height * 2), wide = Int(image.size.width * 2)
        let c = CGContext(data: nil, width: wide, height: pixels, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: false)
        image.draw(in: CGRect(x: 0, y: 0, width: wide, height: pixels))
        NSGraphicsContext.restoreGraphicsState()
        return TestImage.pixel(c.makeImage()!, Int(x / 24 * CGFloat(pixels)), Int(y / 24 * CGFloat(pixels)))
    }
    @Test(arguments: [18, 48] as [CGFloat]) func 待命是模板图_斜的粗p(size: CGFloat) {
        let image = BrandMark.template(size: size)
        #expect(image.isTemplate)
        #expect(image.size == CGSize(width: size, height: size))
        #expect(at(image, 6, 20) == [0, 0, 0, 255])      // 竖的下端在左
        #expect(at(image, 9.4, 9) == [0, 0, 0, 255])     // 往上向右斜
        #expect(at(image, 6, 9)[3] == 0)
        #expect(at(image, 18.6, 9)[3] == 255)            // 碗
        #expect(at(image, 14, 9)[3] == 0)                // 碗里是空的
        #expect(at(image, 18.5, 19.5)[3] == 0)           // 右下角留给状态标记
    }
    @Test func 需要处理带颜色_字母不变_右下角加三角() {
        let image = BrandMark.attention(size: 48, letter: .white, triangle: NSColor(hex: 0xF2B04A))
        #expect(!image.isTemplate)
        #expect(at(image, 6, 20) == [255, 255, 255, 255])
        #expect(at(image, 18.5, 20) == [0xF2, 0xB0, 0x4A, 255])
        #expect(at(image, 15.4, 22)[3] == 255)   // 三角的左下角，圆点到不了这里
        #expect(at(BrandMark.recording(size: 48, letter: .white, dot: .red), 15.4, 22)[3] == 0)
    }
    @Test func 正在录右下角加红点_暂停加双竖() {
        let live = BrandMark.recording(size: 48, letter: .white, dot: NSColor(hex: 0xFF6A5E))
        #expect(!live.isTemplate && live.size == CGSize(width: 48, height: 48))
        #expect(at(live, 6, 20) == [255, 255, 255, 255] && at(live, 18.5, 19.5) == [0xFF, 0x6A, 0x5E, 255])
        let paused = BrandMark.paused(size: 18)
        #expect(paused.isTemplate && paused.size == CGSize(width: 33, height: 18))
        #expect(at(paused, 6, 20) == [0, 0, 0, 255] && at(paused, 18.5, 19.5)[3] == 0)
        #expect(at(paused, 34.7, 12)[3] == 255 && at(paused, 41.3, 12)[3] == 255 && at(paused, 38, 12)[3] == 0)
    }
}

@MainActor @Suite struct 设置外观 {
    private func size(_ view: some View) -> CGSize { NSHostingView(rootView: view).fittingSize }

    @Test func 键帽() {
        #expect(size(KeyCap("⌃⌘S")).height == 22)
        #expect(size(KeyCap("⌃⌥⇧⌘S")).width > size(KeyCap("⌃⌘S")).width)
        #expect(size(EmptyKeyCap()) == CGSize(width: 34, height: 22))
    }
    @Test func 警告条至少高48_长句折行时长高() {
        #expect(size(WarningBar("截图需要「录屏」权限") { Button("去允许") {} }.frame(width: 588)) == CGSize(width: 588, height: 48))
        #expect(size(WarningBar("恢复模式，功能都没有运行") {}.frame(width: 588)).height == 48)
        #expect(size(WarningBar(String(repeating: "很长的原因", count: 40)) {}.frame(width: 300)).height > 48)
    }
    @Test func 各种行的高度() {
        let heights: [(SettingsRowKind, CGFloat)] = [(.component, 44), (.item, 44), (.action, 34), (.shortcut, 38)]
        for (kind, height) in heights { #expect(size(SettingsRow(kind, "区域截图", symbol: "crop") { KeyCap("⌃⌘S") }).height == height) }
        #expect(size(SettingsRow(.item, "搜索", minHeight: 42) { KeyCap("⌃⌘J") }).height == 42)
    }
    @Test func 卡片组在格与格之间画线_有组名时多一行() {
        let row = SettingsRow(.shortcut, "区域截图") { EmptyKeyCap() }
        #expect(size(CardGroup { row }).height == 38)
        #expect(size(CardGroup { ForEach(0..<3) { _ in row } }).height == 116)   // 三行加两条线
        #expect(size(CardGroup { VStack(spacing: 0) { row; row }; row }).height == 115)   // 包成一格的中间没有线
        #expect(size(CardGroup { row; if false { row } }).height == 38)
        #expect(size(CardGroup("图片") { row }).height > 44)
    }
}

@MainActor @Suite struct 浮条 {
    private func look(_ plate: FloatingPlate, _ name: NSAppearance.Name = .aqua) -> CALayer {
        appearance(name).performAsCurrentDrawingAppearance { plate.updateLayer() }
        return plate.layer!
    }
    @Test func 尺寸() {
        _ = NSApplication.shared
        let row = FloatingBar.row([FloatingBarButton("画笔", symbol: "pencil.tip") {}, FloatingBarSeparator(), FloatingBarButton("取消", symbol: "xmark") {}])
        let bar = FloatingBar(row)
        #expect(bar.fittingSize == CGSize(width: 6 + 36 + 2 + 9 + 2 + 36 + 6, height: 44))
        #expect(look(bar).cornerRadius == 12)
        #expect(FloatingBar(FloatingBar.row([FloatingBarButton("复制", title: "复制 ⏎") {}])).fittingSize.height == 44)
        #expect(FloatingBarButton("重试", height: 28) {}.intrinsicContentSize.height == 28)
    }
    @Test func 平时略透_有阴影没有描边() {
        let plate = FloatingPlate()
        plate.isSolid = false
        themed {
            for (name, alpha) in [(NSAppearance.Name.aqua, 0.96), (.darkAqua, 0.97)] {
                let layer = look(plate, name)
                #expect(abs(layer.backgroundColor!.alpha - alpha) < 0.001)
                #expect(layer.borderWidth == 0)
                #expect(layer.shadowOpacity > 0)
            }
        }
    }
    @Test(arguments: [NSAppearance.Name.aqua, .darkAqua]) func 降低透明度或增强对比度时底不透明并有描边(name: NSAppearance.Name) {
        let plate = FloatingPlate()
        #expect(plate.isSolid == FloatingPlate.wantsSolid)
        plate.isSolid = true
        let layer = look(plate, name)
        #expect(layer.backgroundColor?.alpha == 1)
        #expect(layer.borderWidth == 1)
        #expect(layer.borderColor!.alpha > 0)
        #expect(hex(NSColor(cgColor: layer.backgroundColor!)!, name) == (name == .aqua ? 0xF8F8F7 : 0x2C2C2F))
    }
    @Test func 运行中切换降低透明度或增强对比度时跟着变() {
        let plate = FloatingPlate()
        plate.isSolid = !FloatingPlate.wantsSolid
        NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: NSWorkspace.shared)
        #expect(plate.isSolid == FloatingPlate.wantsSolid)
    }
    @Test func 阴影总是朝下() {
        final class Flipped: FloatingPlate { override var isFlipped: Bool { true } }
        #expect(look(FloatingPlate()).shadowOffset.height == -8)
        #expect(look(Flipped()).shadowOffset.height == 8)
    }
    @Test func 按钮的名称_提示与点按() {
        _ = NSApplication.shared   // sendAction 要经过它；单独先跑到这条时还没有
        var count = 0
        let pen = FloatingBarButton("画笔", symbol: "pencil.tip", key: "P") { count += 1 }
        #expect(pen.toolTip == "画笔（P）")
        #expect(pen.cell?.accessibilityLabel() == "画笔")
        #expect(pen.sendAction(pen.action, to: pen.target))
        #expect(count == 1)
        let copy = FloatingBarButton("复制", title: "复制 ⏎") {}
        #expect(copy.title == "复制 ⏎")
        #expect(copy.toolTip == "复制")
        #expect(copy.cell?.accessibilityLabel() == "复制")
    }
    /// 按钮里最亮与最暗处差多少，即图标或文字有多看得清。
    private func contrast(_ button: FloatingBarButton, _ name: NSAppearance.Name) -> CGFloat {
        let bar = FloatingBar(FloatingBar.row([button]))
        bar.isSolid = true
        bar.appearance = appearance(name)
        bar.frame.size = bar.fittingSize
        bar.layoutSubtreeIfNeeded()
        let rep = bar.bitmapImageRepForCachingDisplay(in: bar.bounds)!
        bar.cacheDisplay(in: bar.bounds, to: rep)
        let scale = rep.pixelsWide / Int(bar.bounds.width), edge = 12 * scale   // 避开圆角与次要按钮的底边
        let values = (edge..<rep.pixelsWide - edge).flatMap { x in (edge..<rep.pixelsHigh - edge).map { rep.colorAt(x: x, y: $0)!.redComponent } }
        return values.max()! - values.min()!
    }
    @Test(arguments: [NSAppearance.Name.aqua, .darkAqua]) func 停用的按钮变淡但仍看得清(name: NSAppearance.Name) {
        for button in [FloatingBarButton("遮挡", symbol: "square.fill") {}, FloatingBarButton("保存", isPrimary: false) {}] {
            let normal = contrast(button, name)
            button.isEnabled = false
            let ratio = contrast(button, name) / normal
            #expect(ratio > 0.4 && ratio < 0.6)   // 画板是 0.4；淡两遍时只剩 0.15
        }
    }
    @Test func 选中的工具旁白也知道() {
        let pen = FloatingBarButton("画笔", symbol: "pencil.tip") {}
        pen.isOn = true
        #expect(pen.cell?.accessibilityValue() as? Int == 1)
        #expect(pen.contentTintColor == .alternateSelectedControlTextColor)
        pen.isOn = false
        #expect(pen.cell?.accessibilityValue() as? Int == 0)
        #expect(pen.contentTintColor == .labelColor)
    }
}
