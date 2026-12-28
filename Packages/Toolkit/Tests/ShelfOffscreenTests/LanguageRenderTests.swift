import AppKit
@testable import CaptureShelf
import Contracts
@_spi(Appearance) import Look
import SwiftUI
import Testing
import ToolkitTestSupport

private let shelf = "Packages/Toolkit/Sources/Plugins/Capture/Shelf"

/// 卡片与把手的内容挪到不显示的窗口里画。窗口阴影由系统画，图里没有。
@MainActor @Suite(.serialized, .enabled(if: Gallery.canDraw, "用 shots.sh 出图时才跑，拉长版还要传还没搬的目录")) struct 各语言出图 {
    /// 像一扇窗口的截图：标题栏、几行字、一块图。
    private func shot(_ width: Int, _ height: Int, _ hue: CGFloat, _ rig: Rig) throws -> ImageRef {
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        func fill(_ color: NSColor, _ rect: CGRect) { context.setFillColor(color.cgColor); context.fill(rect) }
        let w = CGFloat(width), h = CGFloat(height)
        fill(NSColor(white: 0.98, alpha: 1), CGRect(x: 0, y: 0, width: w, height: h))
        fill(NSColor(hue: hue, saturation: 0.55, brightness: 0.75, alpha: 1), CGRect(x: 0, y: h - 60, width: w, height: 60))
        for line in 0..<max(0, Int((h - 100) / 46)) { fill(NSColor(white: line % 5 == 0 ? 0.35 : 0.75, alpha: 1), CGRect(x: 40, y: h - 120 - CGFloat(line) * 46, width: w * [0.8, 0.6, 0.72, 0.5][line % 4], height: 16)) }
        return try ImageRef(copying: context.makeImage()!, scale: 2, owner: rig.bench.ledger.host)
    }
    private func put(_ width: Int, _ height: Int, _ hue: CGFloat, _ rig: Rig) async throws {
        rig.pointer = CGPoint(x: 1000, y: 300)   // 用高一点的那块屏幕，三张放得下
        let image = try shot(width, height, hue, rig); defer { image.release() }
        try await rig.bench.run(ShelfComponent.add, from: .captured, input: .image(image))
    }
    /// 四周留白，看得出圆角。
    private func stage(_ view: NSView, _ size: CGSize) -> Offscreen {
        let room = NSView(frame: CGRect(x: 0, y: 0, width: size.width + 48, height: size.height + 48))
        view.frame = CGRect(origin: CGPoint(x: 24, y: 24), size: size)
        room.addSubview(view)
        return Offscreen.host(room, width: room.frame.width, height: room.frame.height)
    }
    private func draw(_ name: String, _ rig: Rig, _ prepare: (ShelfCards) -> Void = { _ in }) throws {
        let cards = try #require(rig.cards), view = try #require(cards.panel.contentView), size = cards.panel.frame.size
        cards.panel.contentView = nil
        #expect(try Gallery.draw("ShelfOffscreenTests-\(name)", from: [shelf], made: ["⌫", "⌘K", "AM", "PM"]) {
            let page = stage(view, size)
            prepare(cards)
            LookState.refresh(page.window)
            return page
        } == [])
    }

    @Test func 展开三张_含长图_悬停的那张有两个按钮() async throws {
        let rig = try Rig.real { $0.timeout = .never }
        for (width, height, hue) in [(1200, 700, 0.6), (900, 4200, 0.35), (1440, 900, 0.05)] as [(Int, Int, CGFloat)] { try await put(width, height, hue, rig) }
        await rig.settle()
        try draw("卡片", rig) { $0.column.cards[1].isHovered = true }
    }
    /// 把手那扇窗只有 22 点宽，另看左右两边。
    @Test(arguments: [ShelfCorner.bottomRight, .bottomLeft]) func 收起的把手(_ corner: ShelfCorner) async throws {
        let rig = try Rig.real { $0.style = .tab; $0.corner = corner }
        for _ in 0..<3 { try await put(400, 300, 0.5, rig) }
        await rig.settle()
        try draw(corner.isRight ? "把手" : "把手-左边", rig)
    }
    /// 键盘选中的框、小图垫的底、备文件时的转圈、左上角时倒过来的次序。
    @Test func 键盘选中_小图_左上角() async throws {
        let rig = try Rig.real { $0.timeout = .never; $0.corner = .topLeft }
        for (width, height, hue) in [(1440, 900, 0.6), (90, 48, 0.35), (1400, 90, 0.1)] as [(Int, Int, CGFloat)] { try await put(width, height, hue, rig) }
        await rig.settle()
        try await rig.bench.run(ShelfComponent.focus)
        rig.key(125); rig.key(125)
        try draw("键盘选中", rig) { $0.column.cards[1].isHovered = true }
    }
    @Test func 提示() async throws {
        for (name, text, isError) in [("复制好了", ShelfChange.cleared.spoken!, false), ("没有权限", ShelfComponent.text(for: .needsPermission(.screenCapture)), true)] {
            let rig = try Rig.real { $0.timeout = .never }
            try await put(1440, 900, 0.6, rig); await rig.settle()
            rig.shelf.notify(text, isError: isError, on: rig.shelf.items[0])
            let toast = try #require(rig.screen.shown.last), view = try #require(toast.contentView), size = toast.frame.size
            toast.contentView = nil
            #expect(try Gallery.draw("ShelfOffscreenTests-提示-\(name)", from: [shelf], made: ["selected", "warning"]) { stage(view, size) } == [])
            rig.shelf.removeAll()
        }
    }
    /// 绳子、夹子和一排缩略图，照屏幕上的位置叠在壁纸前：左半浅、右半深，两种底上都要看得见。
    private func drawLine(_ name: String, _ rig: Rig, _ prepare: (ShelfLine) -> Void = { _ in }) throws {
        let rope = try #require(rig.rope), string = try #require(rope.underlay), views = try [string, rope.panel].map { try #require($0.contentView) }, frames = [string.frame, rope.panel.frame]
        for window in [string, rope.panel] { window.contentView = nil }
        let size = CGSize(width: frames[0].width, height: frames[1].height + 24)
        #expect(try Gallery.draw("ShelfOffscreenTests-\(name)", from: [shelf], made: ["⌫", "⌘K", "AM", "PM"]) {
            let room = NSImageView(image: NSImage(size: size, flipped: false) { area in
                NSColor(hue: 0.12, saturation: 0.08, brightness: 0.96, alpha: 1).setFill(); area.fill()
                NSColor(hue: 0.62, saturation: 0.55, brightness: 0.2, alpha: 1).setFill(); CGRect(x: area.midX, y: 0, width: area.width / 2, height: area.height).fill()
                return true
            })
            room.frame = CGRect(origin: .zero, size: size)
            for (view, frame) in zip(views, frames) {
                view.frame = CGRect(x: frame.minX - frames[0].minX, y: frame.maxY - frames[0].maxY + size.height - frame.height, width: frame.width, height: frame.height)
                room.addSubview(view)
            }
            let page = Offscreen.host(room, width: size.width, height: size.height)
            prepare(rope.line)
            LookState.refresh(page.window)
            return page
        } == [])
    }
    @Test func 晾衣绳三张_含长图与小图_悬停的那张有两个按钮() async throws {
        let rig = try Rig.hung { $0.timeout = .never }
        for (width, height, hue) in [(1440, 900, 0.6), (90, 48, 0.35), (900, 4200, 0.05)] as [(Int, Int, CGFloat)] { try await put(width, height, hue, rig) }
        await rig.settle()
        try drawLine("晾衣绳", rig) { $0.cards[2].isHovered = true }
    }
    /// 放不下时两端渐隐，键盘选中中间一张。
    @Test func 晾衣绳放不下_滚到中间() async throws {
        let rig = try Rig.hung { $0.timeout = .never }
        for index in 0..<9 { try await put(1200, 800, CGFloat(index) / 9, rig) }
        await rig.settle()
        try await rig.bench.run(ShelfComponent.focus)
        for _ in 0..<5 { rig.key(124) }
        rig.line.reveal(rig.line.cards[5])
        try drawLine("晾衣绳-放不下", rig)
    }
    @Test func 设置区_选了晾衣绳() async throws {
        let rig = try Rig.hung()
        #expect(try Gallery.draw("ShelfOffscreenTests-设置-晾衣绳", from: [shelf]) {
            Offscreen.host(CardGroup { ShelfSettingsView(context: rig.bench.settingsContext(for: Rig.id)) }.padding(20).frame(width: 588))
        } == [])
    }
    /// 「截图」页里动作行之后的几行，放进一张卡里画。
    @Test func 设置区() async throws {
        let rig = try Rig.real()
        #expect(try Gallery.draw("ShelfOffscreenTests-设置", from: [shelf]) {
            Offscreen.host(CardGroup { ShelfSettingsView(context: rig.bench.settingsContext(for: Rig.id)) }.padding(20).frame(width: 588))
        } == [])
    }
    /// 画不进图里的：菜单、清单、旁白念的。
    @Test func 清单() async throws {
        let rig = try Rig.real()
        try await put(400, 300, 0.5, rig); await rig.settle()
        let card = rig.column.cards[0], manifest = ShelfComponent.manifest
        var lines = rig.shelf.acts.menu(for: card.item).filter { !$0.isSeparatorItem }.map(\.title)
        lines += [card.accessibilityLabel(), card.accessibilityHelp(), manifest.title, manifest.summary, manifest.background].compactMap(\.self) + manifest.actions.map(\.title)
        lines += [ShelfChange.renewed(card.item), .removed(card.item), .evicted(1), .evicted(2), .cleared].compactMap(\.spoken)
        #expect(try Gallery.draw("ShelfOffscreenTests-清单", from: [shelf], made: ["AM", "PM"]) {
            Offscreen.host(VStack(alignment: .leading, spacing: 4) { ForEach(Array(lines.enumerated()), id: \.offset) { Text(verbatim: $0.element) } }.padding(16).frame(width: 640, alignment: .leading))
        } == [])
    }
}
