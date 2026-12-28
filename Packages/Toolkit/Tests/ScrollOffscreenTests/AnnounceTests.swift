import AppKit
@testable import CaptureScroll
import Contracts
import Foundation
import Testing
import ToolkitTestSupport

/// 复制或保存成功后喊一声「有谁要这张图」（拖放架规格第 2 节「上架」表）。
@MainActor @Suite struct 长截图收场的通知 {
    private static let shelf = ActionDescriptor(id: "test.shelf", title: "收着", accepts: [.image], entries: [.captured])
    private static let pin = ActionDescriptor(id: "capture.pin.pin", title: "钉住", accepts: [.image], entries: [.resultPanel])
    private func rig(_ page: Page = Rig.page, offers: [ActionDescriptor] = [shelf, pin]) throws -> Rig {
        let rig = try Rig(page)
        rig.handoff.offers = offers
        return rig
    }
    /// 「截图收场」入口上收到的图各有多高。
    private func captured(_ rig: Rig) -> [Int] { rig.handoff.calls.filter { $0.entry == .captured }.map(\.height) }
    private func settle() async throws { try await Task.sleep(for: .milliseconds(100)) }

    @Test func 复制通知一次_再复制再保存都不重复() async throws {
        let rig = try rig(), result = try await rig.finished()
        #expect(result.view!.names == ["钉住", "保存", "复制"])   // 接这个入口的不出现在完成窗里
        for turn in 1...2 {
            result.copyImage()
            #expect(await soon { rig.bench.clipboard.writes.count == turn })
        }
        try await result.saveNow()
        try await settle()
        #expect(captured(rig) == [result.picture.height])
        await rig.close()
    }
    @Test func 保存通知一次_再保存再复制都不重复_交完不留在内存() async throws {
        let rig = try rig(), result = try await rig.finished()
        try await result.saveNow()
        #expect(await soon { captured(rig) == [result.picture.height] })
        #expect(await soon { !rig.bench.ledger.entries().contains { $0.bytes >= result.picture.height * 360 * 4 } })
        try await result.saveNow()
        result.copyImage()
        #expect(await soon { rig.bench.clipboard.writes == [.image] })
        try await settle()
        #expect(captured(rig).count == 1)
        await rig.close()
    }
    /// 关窗会删掉暂存的分块，要等那一张合成好。
    @Test func 存完马上关窗_照样通知_暂存清空() async throws {
        let rig = try rig(), result = try await rig.finished(), height = result.picture.height
        rig.press("save", on: "保存这张长截图？")
        result.requestClose()
        #expect(await soon { rig.results.isEmpty })
        #expect(rig.saved.count == 1 && captured(rig) == [height])
        #expect(await soon { rig.bench.ledger.entries().isEmpty } && rig.leftovers.isEmpty)
    }
    @Test func 分段保存_不通知() async throws {
        let rig = try rig(Page(content: Page.numbered(750))), result = try await rig.finished(to: 16_800)
        #expect(result.picture.parts.count == 2)
        rig.press("save", on: "分成 2 张保存？")
        try FileManager.default.createDirectory(at: rig.fakes.files.folder, withIntermediateDirectories: true)
        rig.fakes.files.onPick = { [folder = rig.fakes.files.folder] _ in folder }
        try await result.saveNow()
        try await settle()
        #expect(rig.saved.count == 2 && captured(rig).isEmpty)
        await rig.close()
    }
    @Test func 交给别的工具_取消与失败_不通知() async throws {
        let rig = try rig(), result = try await rig.finished()
        result.view!.press("钉住")
        #expect(await soon { rig.handoff.calls.count == 1 })
        rig.bench.clipboard.error = .failed(.clipboard, "剪贴板写不进")
        result.copyImage()
        #expect(await soon { result.view!.texts.contains("没有复制：剪贴板写不进") })
        rig.fakes.files.onSave = { _ in nil }
        await #expect(throws: ActionError.cancelled) { try await result.saveNow() }
        try await settle()
        #expect(captured(rig).isEmpty && result.isUnsaved)
        await rig.close()
    }
    @Test func 对方没办成_复制与保存照旧_不提示() async throws {
        let rig = try rig(), copied = try await rig.finished()
        rig.handoff.error = .failed(.image, "放不下")
        copied.copyImage()
        #expect(await soon { captured(rig).count == 1 } && copied.isCopied && copied.view!.texts.contains("已复制"))
        let saved = try await rig.finished()
        try await saved.saveNow()
        #expect(await soon { captured(rig).count == 2 } && saved.savedURL != nil && saved.view!.texts.contains("已保存"))
        #expect(await soon { !rig.bench.ledger.entries().contains { $0.bytes >= saved.picture.height * 360 * 4 } })
        #expect(rig.asked.isEmpty)
        await rig.close()
    }
    @Test func 对方迟迟不返回时停用_不等它_账上归零() async throws {
        let rig = try rig(), gate = Gate(), result = try await rig.finished()
        rig.handoff.gate = gate
        try await result.saveNow()
        #expect(await soon { gate.arrivals == 1 })
        await rig.close()
        gate.open()
    }
    /// 整张合成要几十到几百 MiB，没有人要就不该花。
    @Test func 没有人接时_保存不另外合成整张() async throws {
        let rig = try rig(offers: [Self.pin]), result = try await rig.finished()
        var seen: Set<String> = []
        let watch = rig.bench.ledger.changes.observe { [ledger = rig.bench.ledger] in seen.formUnion(ledger.entries().map(\.label)) }
        defer { watch.cancel() }
        try await result.saveNow()
        try await settle()
        #expect(!seen.isEmpty && !seen.contains("合成长截图") && rig.handoff.calls.isEmpty)
        await rig.close()
    }
}
