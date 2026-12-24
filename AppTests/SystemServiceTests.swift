import AppKit
import Contracts
import Foundation
@testable import MacToolkit
import Testing
import UniformTypeIdentifiers

private final class RefusingPasteboard: NSPasteboard {
    override func writeObjects(_ objects: [any NSPasteboardWriting]) -> Bool { false }
}

@MainActor @Suite struct 剪贴板 {
    let ledger = Ledger()
    /// 自己命名的剪贴板，不碰用户的。
    func withClipboard(_ body: @MainActor (SystemClipboard, NSPasteboard) async throws -> Void) async throws {
        let board = NSPasteboard(name: .init("MacToolkitTests.\(UUID().uuidString)"))
        defer { board.releaseGlobally() }
        try await body(SystemClipboard(owner: ledger.host, pasteboard: board), board)
    }

    @Test func 图像只写PNG_再读回像素与倍率一致() async throws {
        try await withClipboard { clipboard, board in
            let image = try sampleImage(ledger.host)
            try await clipboard.write(.image(image))
            #expect(board.pasteboardItems?.count == 1 && board.pasteboardItems?.first?.types == [.png])
            image.release()
            guard case .image(let back) = try await clipboard.read([.image]) else { Issue.record("应读到图像"); return }
            #expect(back.width == 8 && back.height == 6 && back.scale == 2)
            let pixels = try back.cgImage()
            #expect(pixel(pixels, 1, 1) == [0, 255, 0, 255] && pixel(pixels, 2, 2) == [255, 0, 0, 255])
            #expect(ledger.entries().count == 1)
            back.release(); #expect(ledger.entries().isEmpty)
        }
    }

    @Test func 文字与双语结果() async throws {
        try await withClipboard { clipboard, board in
            try await clipboard.write(.text("你好"))
            guard case .text("你好") = try await clipboard.read([.text, .image]) else { Issue.record("应读到文字"); return }
            try await clipboard.write(.lines([TextLine("Hello", translation: "你好"), TextLine("World")]))
            #expect(board.string(forType: .string) == "Hello\n你好\nWorld")
        }
    }

    @Test func 空或类型不符时明说_写入失败不清空原内容() async throws {
        try await withClipboard { clipboard, board in
            func fails(_ body: @MainActor () async throws(ActionError) -> Void) async -> Bool {
                do throws(ActionError) { try await body(); return false } catch {
                    if case .failed(.clipboard, _) = error { return true }
                    return false
                }
            }
            #expect(await fails { () async throws(ActionError) in _ = try await clipboard.read([.image]) })
            try await clipboard.write(.text("原内容"))
            #expect(await fails { () async throws(ActionError) in _ = try await clipboard.read([.image]) })
            for nothing in [Content.empty, .text(""), .lines([]), .lines([TextLine("")])] {
                #expect(await fails { () async throws(ActionError) in try await clipboard.write(nothing) })
            }
            let released = try sampleImage(ledger.host); released.release()
            await #expect(throws: ActionError.stale) { try await clipboard.write(.image(released)) }
            #expect(board.string(forType: .string) == "原内容")
        }
    }

    @Test func 系统拒收时说明没写进去() async throws {
        try await withClipboard { clipboard, board in
            // 系统没有办法让写入按需失败，临时换掉这一个剪贴板对象的类。
            let original: AnyClass = try #require(object_getClass(board))
            object_setClass(board, RefusingPasteboard.self)
            defer { object_setClass(board, original) }
            await #expect(throws: ActionError.failed(.clipboard, "没能写入剪贴板，再试一次")) { try await clipboard.write(.text("x")) }
        }
    }

    @Test func 拷贝的文件只按文件处理() async throws {
        let folder = temporaryFolder(); defer { try? FileManager.default.removeItem(at: folder) }
        let picture = folder.appending(path: "图.png"), note = folder.appending(path: "记录.txt")
        try sampleImage(ledger.host).pngData().write(to: picture); try Data("x".utf8).write(to: note)
        try await withClipboard { clipboard, board in
            board.clearContents(); board.writeObjects([picture as NSURL])
            guard case .image(let image) = try await clipboard.read([.image]) else { Issue.record("图片文件应读成图像"); return }
            #expect(image.width == 8); image.release()
            board.clearContents(); board.writeObjects([note as NSURL])
            await #expect(throws: ActionError.self) { try await clipboard.read([.image, .text]) }   // 不拿文件名冒充文字
            guard case .file(let file) = try await clipboard.read([.file]) else { Issue.record("应读到文件"); return }
            #expect(file.url.lastPathComponent == "记录.txt")
            board.clearContents(); board.writeObjects([picture as NSURL, note as NSURL])
            await #expect(throws: ActionError.failed(.clipboard, "剪贴板里有多个文件，一次只能用一个")) { try await clipboard.read([.file]) }
        }
    }
}

/// 面板选定之后的一半，不碰面板。
@MainActor @Suite struct 选来的图片 {
    @Test func 图与文件名一起给_读不了照旧报错() async throws {
        let ledger = Ledger(), folder = temporaryFolder(), url = folder.appending(path: "收据 3.png"); defer { try? FileManager.default.removeItem(at: folder) }
        let image = try sampleImage(ledger.host), files = SystemImageFiles(owner: ledger.host, choose: { _ in nil })
        try image.pngData().write(to: url); image.release()
        let picked = try await files.open(url)
        #expect(picked.name == "收据 3.png" && picked.image.width == 8 && picked.image.height == 6)
        picked.image.release(); #expect(ledger.entries().isEmpty)
        await #expect(throws: ActionError.failed(.file, "读不了这个文件，可能被移走或没有权限")) { _ = try await files.open(folder.appending(path: "没有.png")) }
    }
}

@MainActor @Suite(.serialized, .ownsScreen) struct 图片文件 {
    let ledger = Ledger(), folder = temporaryFolder()
    func files(_ url: URL?) -> SystemImageFiles { SystemImageFiles(owner: ledger.host, choose: { _ in url }) }
    func contents() throws -> [String] { try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted() }

    @Test func 保存后可原样读回_覆盖已有文件_不留临时文件() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appending(path: "图.png")
        try Data("旧".utf8).write(to: url)
        let image = try sampleImage(ledger.host)
        let saved = try await files(url).save(image, suggestedName: "图")
        let names = try contents()
        #expect(saved == FileRef(url, grant: .ownExport) && names == ["图.png"])
        image.release()
        let back = try await files(url).pick()
        let pixels = try back.cgImage()
        #expect(back.width == 8 && back.scale == 2 && pixel(pixels, 0, 0) == [0, 255, 0, 255])
        let named = try await files(url).pickNamed()
        #expect(named.name == "图.png" && named.image.width == 8)
        await #expect(throws: ActionError.cancelled) { _ = try await files(nil).pickNamed() }
        back.release(); named.image.release(); #expect(ledger.entries().isEmpty)
    }

    @Test func 失败或取消都不动已有文件_不留半成品() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appending(path: "图.png")
        try Data("旧".utf8).write(to: url)
        let image = try sampleImage(ledger.host)
        await #expect(throws: ActionError.cancelled) { try await files(nil).save(image, suggestedName: "图") }
        let task = Task { try await SystemImageFiles(owner: ledger.host, choose: { _ in withUnsafeCurrentTask { $0?.cancel() }; return url }).save(image, suggestedName: "图") }
        guard case .failure(let error) = await task.result, error as? ActionError == .cancelled else { Issue.record("选定位置后取消应按取消结束"); return }
        let blocked = folder.appending(path: "只读"); try FileManager.default.createDirectory(at: blocked, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o500])
        do { _ = try await files(blocked.appending(path: "图.png")).save(image, suggestedName: "图"); Issue.record("只读文件夹应失败") } catch {
            guard case .failed(.file, _) = error else { Issue.record("\(error)"); return }
        }
        let names = try contents()
        #expect(try Data(contentsOf: url) == Data("旧".utf8) && names == ["只读", "图.png"].sorted())
        #expect(try FileManager.default.contentsOfDirectory(atPath: blocked.path).isEmpty)
    }

    @Test func 不是图片或读不到时说明原因() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let text = folder.appending(path: "假.png"); try Data("不是图片".utf8).write(to: text)
        do { _ = try await files(text).pick(); Issue.record("应失败") } catch { guard case .failed(.image, _) = error else { Issue.record("\(error)"); return } }
        do { _ = try await files(folder.appending(path: "没有.png")).pick(); Issue.record("应失败") } catch { guard case .failed(.file, _) = error else { Issue.record("\(error)"); return } }
        #expect(ImageDecoding.types.contains(.png) && ImageDecoding.types.contains(.jpeg) && !ImageDecoding.types.contains(.svg))
    }

    @Test func 相机方向标记会摆正_密度不当作屏幕倍率() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appending(path: "照片.png"), image = try sampleImage(ledger.host)
        let out = try #require(CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(out, try image.cgImage(), [kCGImagePropertyOrientation: 6, kCGImagePropertyDPIWidth: 300, kCGImagePropertyDPIHeight: 300] as CFDictionary)
        #expect(CGImageDestinationFinalize(out))
        let back = try await files(url).pick()
        let pixels = try back.cgImage()
        #expect(back.width == 6 && back.height == 8 && back.scale == 1 && pixel(pixels, 5, 0) == [0, 255, 0, 255])   // 顺时针转 90°，左上角到右上角
    }

    /// 真实的系统面板。
    @Test func 面板开着时取消任务_面板收起并按取消结束() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let image = try sampleImage(ledger.host), real = SystemImageFiles(owner: ledger.host, focus: FocusKeeper())
        for isSaving in [true, false] {
            let task = Task { () -> ActionError? in
                do throws(ActionError) {
                    if isSaving { _ = try await real.save(image, suggestedName: "自动测试") } else { _ = try await real.pick() }
                    return nil
                } catch { return error }
            }
            #expect(await eventually { NSApp.windows.contains { $0 is NSSavePanel && $0.isVisible } })
            task.cancel()
            #expect(await task.value == .cancelled)
            #expect(await eventually { !NSApp.windows.contains { $0 is NSSavePanel && $0.isVisible } })
        }
    }

    @Test func 提示窗随取消收起() async {
        let alert = NSAlert(); alert.messageText = "自动测试，会立即消失"
        let task = Task { await Prompt.show(alert, focus: FocusKeeper()) }
        #expect(await eventually { alert.window.isVisible })
        task.cancel()
        #expect(await task.value == .cancel && !alert.window.isVisible)
    }
}

@MainActor @Suite struct 系统事件 {
    @Test func 有人订阅才监听_最后一个离开就撤掉() {
        let workspace = NotificationCenter(), distributed = NotificationCenter(), local = NotificationCenter()
        let monitor = SystemEventMonitor(workspace: workspace, distributed: distributed, local: local)
        distributed.post(name: Notification.Name("com.apple.screenIsLocked"), object: nil)
        #expect(!monitor.isListening)
        var first: [SystemEvent] = [], second: [SystemEvent] = []
        let a = monitor.observe { first.append($0) }, b = monitor.observe { second.append($0) }
        distributed.post(name: Notification.Name("com.apple.screenIsLocked"), object: nil)
        distributed.post(name: Notification.Name("com.apple.screenIsUnlocked"), object: nil)
        workspace.post(name: NSWorkspace.screensDidSleepNotification, object: nil)
        a.cancel(); a.cancel()                                            // 重复取消只减一次
        workspace.post(name: NSWorkspace.willSleepNotification, object: nil)
        workspace.post(name: NSWorkspace.didWakeNotification, object: nil)
        local.post(name: NSApplication.didChangeScreenParametersNotification, object: nil)
        #expect(first == [.locked, .unlocked, .locked] && second == [.locked, .unlocked, .locked, .willSleep, .didWake, .displaysChanged])
        b.cancel(); #expect(!monitor.isListening)
        workspace.post(name: NSWorkspace.willSleepNotification, object: nil); #expect(second.count == 6)
        let c = monitor.observe { _ in }; #expect(monitor.isListening); c.cancel()
    }
}
