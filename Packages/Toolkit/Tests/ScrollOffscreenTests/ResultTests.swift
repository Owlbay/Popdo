import AppKit
@testable import CaptureScroll
import Contracts
import Foundation
import ImageIO
import Testing
import ToolkitTestSupport

@MainActor @Suite struct 完成之后 {
    private let page = Rig.page
    private func decode(_ url: URL) throws -> (image: CGImage, info: [CFString: Any]) {
        let source = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
        return (try #require(CGImageSourceCreateImageAtIndex(source, 0, nil)), CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] ?? [:])
    }

    @Test func 顶栏与正文的次序和位置() async throws {
        let rig = try Rig()
        rig.handoff.offers = [ActionDescriptor(id: "ocr.text", title: "OCR", accepts: [.image], entries: [.resultPanel]), ActionDescriptor(id: "capture.editor.open", title: "编辑", accepts: [.image], entries: [.resultPanel]),
                              ActionDescriptor(id: "capture.pin.pin", title: "钉住", accepts: [.image], entries: [.resultPanel]), ActionDescriptor(id: "record.x", title: "视频的", accepts: [.video], entries: [.resultPanel])]
        let result = try await rig.finished(), view = result.view!
        let screen = Offscreen.host(view, width: 900, height: 560)
        #expect(view.names == ["编辑", "钉住", "OCR", "保存", "复制"] && view.texts == ["360 × \(result.picture.height)"])
        #expect(view.overview.frame == CGRect(x: 0, y: 52, width: 150, height: 508) && view.page.image.width == 360)
        #expect(view.buttons[3].frame.size == CGSize(width: 36, height: 32) && view.buttons[4].frame.maxX == 888 && view.buttons[4].frame.minX - view.buttons[3].frame.maxX == 8)
        #expect(await soon { view.page.isLoaded && view.overview.thumbnail != nil })
        // 概览跳转，正文跟着走，黄框也跟着。
        view.overview.onMove(300)
        screen.layOut(width: 900, height: 560)
        #expect(abs(view.overview.visible.lowerBound - 300) < 1)
        #expect(await soon { view.page.isLoaded })
        await rig.close()
    }
    /// 正文按块读，拼起来与成图一样。
    @Test func 正文逐像素照成图() async throws {
        let rig = try Rig(), result = try await rig.finished(to: 700), view = result.view!, height = result.picture.height
        let screen = Offscreen.host(view, width: 900, height: 52 + CGFloat(height))
        #expect(await soon { view.page.isLoaded })
        let whole = Page.read(screen.image(scale: 1)), left = 150 + Int(view.page.image.minX), expected = page.whole(to: 700)
        let shown = whole[52...].map { Array($0[left..<left + 360]) }
        #expect(shown.count == height && zip(shown, expected).allSatisfy { row, wanted in zip(row, wanted).allSatisfy { a, b in stride(from: 0, to: 24, by: 8).allSatisfy { abs(Int(a >> $0 & 255) - Int(b >> $0 & 255)) <= 2 } } })
        await rig.close()
    }
    @Test func 复制写进剪贴板_关窗不再问_暂存清空() async throws {
        let rig = try Rig(), result = try await rig.finished()
        result.copyImage()
        #expect(await soon { result.isCopied } && rig.bench.clipboard.writes == [.image] && rig.bench.clipboard.image?.height == result.picture.height)
        #expect(result.view!.texts.contains("已复制") && !result.isUnsaved && rig.component!.unsaved.isEmpty)
        result.requestClose()
        #expect(await soon { rig.results.isEmpty } && rig.asked.isEmpty && rig.leftovers.isEmpty && rig.bench.ledger.entries().isEmpty)
    }
    @Test func 剪贴板写不进就说原因_仍算没处理完() async throws {
        let rig = try Rig(), result = try await rig.finished()
        rig.bench.clipboard.error = .failed(.clipboard, "剪贴板写不进")
        result.copyImage()
        #expect(await soon { result.view!.texts.contains("没有复制：剪贴板写不进") } && result.isUnsaved)
        await rig.close()
    }
    @Test func 交给别的工具的是整张_交完不留在内存() async throws {
        let rig = try Rig()
        rig.handoff.offers = [ActionDescriptor(id: "capture.pin.pin", title: "钉住", accepts: [.image], entries: [.resultPanel])]
        let result = try await rig.finished()
        result.view!.press("钉住")
        #expect(await soon { rig.handoff.calls.count == 1 } && rig.handoff.calls[0].height == result.picture.height && rig.handoff.calls[0].entry == .resultPanel)
        #expect(await soon { !rig.bench.ledger.entries().contains { $0.bytes >= result.picture.height * 360 * 4 } })
        await rig.close()
    }
    /// 合成一张要几百 MiB，连点几下只能合成一张、只交一次。
    @Test func 连点只交一次_等久了说一声_交完可以再交() async throws {
        let rig = try Rig(), gate = Gate()
        rig.handoff.offers = ["编辑", "钉住"].map { ActionDescriptor(id: ActionID("test.\($0)"), title: $0, accepts: [.image], entries: [.resultPanel]) }
        rig.handoff.gate = gate
        let result = try await rig.finished(), view = result.view!
        for name in ["钉住", "钉住", "编辑", "钉住"] { view.press(name) }
        #expect(await soon { view.texts.contains("正在准备「钉住」") })
        view.press("钉住")
        gate.open()
        #expect(await soon { !view.texts.contains("正在准备「钉住」") } && rig.handoff.calls.map(\.action) == ["test.钉住"])
        view.press("编辑")
        #expect(await soon { rig.handoff.calls.count == 2 })
        try await Task.sleep(for: .milliseconds(400))
        #expect(view.toast == nil)   // 很快就好的不说
        await rig.close()
    }

    // MARK: 保存

    @Test func 存成PNG_像素与密度都对_能在访达里看() async throws {
        let rig = try Rig(), result = try await rig.finished(to: 700)
        try await result.saveNow()
        let (image, info) = try decode(rig.fakes.files.saved[0])
        #expect(Page.read(image) == page.whole(to: 700) && image.colorSpace?.name == CGColorSpace.sRGB && (info[kCGImagePropertyDPIWidth] as? Double).map { abs($0 - 72) < 0.1 } == true)
        #expect(rig.fakes.files.names[0].wholeMatch(of: /长截图 \d\d-\d\d \d\d\.\d\d\.png/) != nil && !result.isUnsaved)
        result.view!.press("在访达中显示")
        #expect(rig.fakes.files.revealed == [[rig.fakes.files.saved[0]]])
        result.requestClose()
        #expect(await soon { rig.results.isEmpty } && rig.asked.isEmpty && rig.saved.count == 1)
    }
    @Test func 没处理完就关要问_三种答法() async throws {
        let rig = try Rig(), result = try await rig.finished()
        result.requestClose()
        #expect(await soon { rig.asked.count == 1 } && rig.asked == ["保存这张长截图？"] && rig.fakes.prompts.asked[0].detail == "不保存就会丢失。")
        #expect(await eventually { !result.isClosed } && rig.results.count == 1)
        rig.press("save", on: "保存这张长截图？")
        try await Task.sleep(for: .milliseconds(30))
        result.requestClose()
        #expect(await soon { rig.results.isEmpty } && rig.saved.count == 1)
        let other = try await rig.finished()
        rig.press("discard", on: "保存这张长截图？")
        other.requestClose()
        #expect(await soon { rig.results.isEmpty } && rig.saved.count == 1)
        await rig.close()
    }
    @Test func 空间不足时长图还在_换个位置再存() async throws {
        let rig = try Rig(), result = try await rig.finished()
        rig.fakes.files.error = .failed(.diskFull, "磁盘空间不足")
        rig.fakes.prompts.answer = { [files = rig.fakes.files] question in
            guard question.title == "没有保存" else { return nil }
            files.error = nil
            return Answer(button: "again")
        }
        try await result.saveNow()
        #expect(rig.fakes.prompts.asked[0].detail == "「\(rig.fakes.files.folder.lastPathComponent)」空间不足，长图还在。" && rig.saved.count == 1 && rig.fakes.files.names.count == 2)
        await rig.close()
    }
    @Test func 文件夹写不进去才请用户换位置() async throws {
        let rig = try Rig(), result = try await rig.finished()
        let locked = rig.fakes.files.folder.appending(path: "只读"), manager = FileManager.default
        try manager.createDirectory(at: locked, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o500])
        defer { try? manager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: locked.path) }
        rig.fakes.files.onSave = { locked.appending(path: $0) }
        await #expect(throws: ActionError.self) { try await result.saveNow() }
        #expect(rig.asked == ["没有保存"] && rig.fakes.prompts.asked[0].detail == "「只读」存不进去，长图还在。")
        await rig.close()
    }
    /// 不是那个文件夹的缘故，换到哪里都没用。
    @Test func 暂存的分块读不出来就照实说_不叫人换位置() async throws {
        let tall = Page(content: Page.numbered(750))
        for row in [3_000, 16_800] {
            let rig = try Rig(tall), result = try await rig.finished(to: row)
            rig.press("save", on: "分成 2 张保存？")
            try FileManager.default.createDirectory(at: rig.fakes.files.folder, withIntermediateDirectories: true)
            rig.fakes.files.onPick = { [folder = rig.fakes.files.folder] _ in folder }
            for name in rig.leftovers { try FileManager.default.removeItem(at: rig.fakes.folders.existing(.cache, of: rig.id)!.appending(path: name)) }
            await #expect(throws: ActionError.failed(.told, "长截图的临时文件读不出来")) { try await result.saveNow() }
            #expect(!rig.asked.contains("没有保存") && result.view!.texts.contains("没有保存：长截图的临时文件读不出来") && result.isUnsaved && rig.saved.isEmpty)
            await rig.close()
        }
    }
    @Test func 取消保存_不算失败_什么都没变() async throws {
        let rig = try Rig(), result = try await rig.finished()
        rig.fakes.files.onSave = { _ in nil }
        await #expect(throws: ActionError.cancelled) { try await result.saveNow() }
        #expect(rig.asked.isEmpty && result.isUnsaved && rig.saved.isEmpty)
        await rig.close()
    }

    // MARK: 分段

    @Test func 超过单张上限_只能分段保存_重名换一批名字_取消不留半成品() async throws {
        let tall = Page(content: Page.numbered(750)), rig = try Rig(tall)
        rig.handoff.offers = [ActionDescriptor(id: "capture.pin.pin", title: "钉住", accepts: [.image], entries: [.resultPanel])]
        let result = try await rig.finished(to: 16_800), height = 17_400
        #expect(result.picture.height == height && result.picture.parts.count == 2)
        #expect(result.view!.names == ["分段保存…"] && result.view!.texts == ["360 × \(height)", "超过单张上限，只能分段保存"])
        result.copyImage()
        #expect(rig.bench.clipboard.writes.isEmpty)

        await #expect(throws: ActionError.cancelled) { try await result.saveNow() }   // 默认按「取消」
        #expect(rig.asked == ["分成 2 张保存？"] && rig.fakes.prompts.asked[0].detail == "高 \(height) 像素，单张最高 16384。" && rig.fakes.files.picks.isEmpty)
        rig.press("save", on: "分成 2 张保存？")
        try FileManager.default.createDirectory(at: rig.fakes.files.folder, withIntermediateDirectories: true)
        rig.fakes.files.onPick = { [folder = rig.fakes.files.folder] _ in folder }
        try Data().write(to: rig.fakes.files.folder.appending(path: "\(result.name) (2).png"))
        try await result.saveNow()
        #expect(rig.saved == ["\(result.name) (2).png", "\(result.name) 2 (1).png", "\(result.name) 2 (2).png"].sorted())
        let parts = try [1, 2].map { try decode(rig.fakes.files.folder.appending(path: "\(result.name) 2 (\($0)).png")).image }
        #expect(parts.flatMap(Page.read) == tall.whole(to: 16_800) && !result.isUnsaved)

        // 选了不能写的地方。
        rig.fakes.files.onPick = { [folder = rig.fakes.files.folder] _ in folder.appending(path: "没有这个文件夹") }
        await #expect(throws: ActionError.self) { try await result.saveNow() }
        #expect(rig.asked.last == "没有保存" && rig.fakes.prompts.asked.last!.detail == "「没有这个文件夹」存不进去，长图还在。" && rig.saved.count == 3)
        await rig.close()
    }

    // MARK: 键盘

    private final class Commands: DoneCommands {
        var log: [String] = []
        func save() { log.append("存") }
        func copyImage() { log.append("复制") }
        func requestClose() { log.append("关") }
    }
    /// A22：不用鼠标也能做完。
    @Test func 固定按键与Tab轮转() async throws {
        let rig = try Rig(), result = try await rig.finished(to: 1500), commands = Commands(), view = result.view!
        _ = NSApplication.shared
        let window = DoneWindow(view, commands: commands)
        view.layoutSubtreeIfNeeded()
        func press(_ code: UInt16, _ text: String, _ modifiers: NSEvent.ModifierFlags = []) {
            let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: text, charactersIgnoringModifiers: text, isARepeat: false, keyCode: code)!
            if modifiers.contains(.command) { _ = window.performKeyEquivalent(with: event) } else { window.sendEvent(event) }
        }
        press(1, "s", .command); press(8, "c", .command); press(13, "w", .command); press(53, "\u{1b}")
        #expect(commands.log == ["存", "复制", "关", "关"] && !window.windowShouldClose(window) && commands.log.last == "关")
        window.makeFirstResponder(view.page)
        press(48, "\t")
        #expect((window.firstResponder as? NSButton)?.accessibilityLabel() == "保存")
        press(48, "\t"); press(48, "\t")
        #expect(window.firstResponder === view.page)
        #expect(ScrollComponent.manifest.actions.compactMap(\.suggestedKey).count == 4)
        // 在正文上，方向键与翻页键看得完整张。
        let clip = view.page.enclosingScrollView!.contentView, seen = clip.bounds.height, end = view.page.bounds.height - seen
        #expect(end > seen)
        for (code, text, modifiers, expected) in [(125, "\u{F701}", [], 40), (126, "\u{F700}", [], 0), (126, "\u{F700}", [], 0), (49, " ", [], seen - 40), (49, " ", .shift, 0),
                                                  (121, "\u{F72D}", [], seen - 40), (116, "\u{F72C}", [], 0), (119, "\u{F72B}", [], end), (125, "\u{F701}", [], end), (115, "\u{F729}", [], 0)] as [(UInt16, String, NSEvent.ModifierFlags, CGFloat)] {
            press(code, text, modifiers)
            #expect(abs(clip.bounds.minY - expected) < 1, "\(code)：\(clip.bounds.minY)，应为 \(expected)")
        }
        press(119, "\u{F72B}")
        #expect(abs(view.overview.visible.upperBound - CGFloat(result.picture.height)) < 2)   // 概览的黄框跟着走
        window.close()
        await rig.close()
    }
}

/// 自己写的分条编码：别的软件读得出，像素一个不差。
@Suite struct 分条编码 {
    @Test(arguments: [false, true]) @MainActor func 两种色域都原样(_ isWide: Bool) async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "LongPNG-\(UUID().uuidString)"), ledger = Ledger(), owner = Owner(component: "capture.scroll", ledger: ledger)
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let bench = Bench(plugin: "test"), center = bench.addWorkload().center, work = center.service(for: owner), job = try work.begin("长截图", .longCapture), page = Rig.page
        let take = try ScrollTake(format: PageFormat(width: 360, scale: 2, isWideGamut: isWide), root: folder, owner: owner, workload: work, job: job, chunkRows: 256)
        for row in [0, 400, 800] { _ = try await take.accept(page.frame(at: row)) }
        let picture = try await take.finish(), file = folder.appending(path: "图.png")
        try LongPNG.write(picture, 100..<1300, to: file)
        let source = try #require(CGImageSourceCreateWithURL(file as CFURL, nil)), image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        #expect(image.width == 360 && image.height == 1200 && image.colorSpace?.isWideGamutRGB == isWide)
        let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        #expect((info?[kCGImagePropertyDPIWidth] as? Double).map { abs($0 - 144) < 0.1 } == true)
        // 换到 sRGB 会取整，广色域的在它自己的空间里比。
        let context = CGContext(data: nil, width: 360, height: 1200, bitsPerComponent: 8, bytesPerRow: 1440, space: image.colorSpace!, bitmapInfo: PageFormat.bitmap)!
        context.draw(image, in: CGRect(x: 0, y: 0, width: 360, height: 1200))
        let pixels = context.data!.assumingMemoryBound(to: UInt32.self), rows = (0..<1200).map { row in (0..<360).map { pixels[row * 360 + $0] | 0xFF00_0000 } }
        #expect(rows == Array(page.whole(to: 800)[100..<1300]))
        #expect(throws: (any Error).self) { try LongPNG.write(picture, 0..<10, to: file) }   // 从不覆盖
        picture.release(); job.finish()
    }
}
