import AppKit
@testable import CaptureEditor
import Contracts
import Foundation
@testable import MacToolkit
import Testing

/// 保存面板的结果由测试给定。
@MainActor private final class Panel: ImageFiles {
    var error: ActionError?
    func pick() async throws(ActionError) -> ImageRef { throw .cancelled }
    func load(_ file: FileRef) async throws(ActionError) -> ImageRef { throw .cancelled }
    func save(_ image: ImageRef, suggestedName: String) async throws(ActionError) -> FileRef { try await save(image, suggestedName: suggestedName) {} }
    func save(_ image: ImageRef, suggestedName: String, onChosen: @escaping @MainActor () -> Void) async throws(ActionError) -> FileRef {
        if let error { throw error }
        return FileRef(.desktopDirectory.appending(path: "\(suggestedName).png"), grant: .ownExport)
    }
}

/// 真实的编辑窗口（不显示）配真实的逐项处理规则。
@MainActor @Suite struct 裁剪没确认时逐项处理 {
    @Test func 取消或存不进去仍算没处理_失败写明原因_存成才算() async throws {
        _ = NSApplication.shared
        let ledger = Ledger(), owner = ledger.host, panel = Panel()
        let context = try #require(CGContext(data: nil, width: 400, height: 300, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let image = try ImageRef(copying: #require(context.makeImage()), scale: 1, owner: owner)
        let canvas = try Canvas(title: "图片 1", fileName: "截图", backdrop: Backdrop(image, owner: owner), tool: .crop, target: nil, styles: StyleBook(), owner: owner)
        let editor = EditorController(canvas, services: .init(owner: owner, clipboard: nil, files: panel, handoff: nil))
        canvas.previewCrop(CGRect(x: 50, y: 60, width: 200, height: 100))
        let item = try #require(editor.unsaved)
        let model = UnsavedModel([("capture.editor", item)], for: .closing("截图"), in: Catalog(host: HostComponent.manifest, plugins: Composition.plugins)) { _ in [editor.unsaved].compactMap(\.self) }

        panel.error = .cancelled
        model.save(item.id); await model.saving?.value
        #expect(!model.isSettled && model.rows[0].detail == "编辑中" && model.rows[0].failure == nil)
        panel.error = .failed(.diskFull, "")
        model.save(item.id); await model.saving?.value
        #expect(!model.isSettled && model.rows[0].failure == "磁盘已满，没有保存" && model.title == "关闭截图前，处理 1 项未保存内容")   // 有原因，按钮就是「换个位置…」
        panel.error = nil
        model.save(item.id); await model.saving?.value
        #expect(model.isSettled && model.rows[0].isSaved && model.rows[0].detail == "桌面 / 截图.png" && canvas.document.crop?.width == 200)

        editor.close(); await editor.finishWork()
        #expect(ledger.entries().isEmpty)
    }
}
