import AppKit
@testable import ClipboardHistory
import Contracts
import Foundation
import SwiftUI
import Testing
import ToolkitTestSupport
import Words

private let sources = ["Packages/Toolkit/Sources/Plugins/Clipboard"]
/// 复制来的字、文件名、应用名是用户的内容，各语言都一样；「编辑」「钉住」是替身给图片交接造的动作。
private let history = ["周四前把二期报价发给采购", "https://a.example/quote", "二期报价单.pdf", "验收清单.xlsx", "项目周会纪要", "测试环境的账号", "二期", "验收", "清单", "报价", "备忘录", "文本编辑", "没有的"]
private let made = history + ["第", "条", "内容", "正文", "编辑", "钉住", "warning", "doc", "KB", "MB", "GB", "⌘E", "⌘D", "/Users/a/二期/验收/二期报价单.pdf", "/Users/a/二期/验收/验收清单.xlsx",
    // 系统按地区排的日期，拉长版也照中文排。
    "周一", "周三", "1月17日", "2026年12月23日"]
private let files = [URL(filePath: "/Users/a/二期/验收/二期报价单.pdf"), URL(filePath: "/Users/a/二期/验收/验收清单.xlsx")]

/// 面板、设置区、清理面板，以及画不进图里的清单。窗口不建。
@MainActor @Suite(.serialized, .enabled(if: Gallery.canDraw, "用 shots.sh 出图时才跑，拉长版还要传还没搬的目录")) struct 各语言出图 {
    private func draw(_ name: String, _ make: () -> Offscreen) throws {
        #expect(try Gallery.draw("ClipboardHistoryComponentTests-\(name)", from: sources, made: made, make) == [], "\(name)")
    }
    private func panel(_ name: String, _ model: HistoryPanelModel) throws {
        try draw("面板-\(name)") {
            let page = Offscreen.host(HistoryPanelView(model: model, field: HistoryPanel.makeField()), width: HistoryLayout.width)
            for _ in 0..<3 { RunLoop.current.run(until: .now + 0.03); page.layOut(width: page.size.width) }
            return page
        }
    }
    private func section(_ name: String, _ model: HistorySettingsModel, _ context: SettingsContext, width: CGFloat = 588) throws {
        try draw("设置-\(name)") {
            let page = Offscreen.host(VStack(alignment: .leading, spacing: 8) { HistoryStatusRow(model: model); HistorySettingsSection(model: model) }, width: width)
            for _ in 0..<3 { RunLoop.current.run(until: .now + 0.03); page.layOut(width: width) }
            return page
        }
    }
    private static func forever() -> Policy { Policy(keep: nil, count: nil, megabytes: nil) }
    /// 列表里从新到旧：今天、昨天、本周、更早、去年。
    private func filled(_ faults: StoreFaults = StoreFaults()) async throws -> (Rig, HistoryComponent) {
        let rig = try Rig { $0.policy = Self.forever(); $0.excluded = [ExcludedApp(bundleID: "com.example.notes", name: "备忘录")] }
        rig.handoff.offered = [ActionDescriptor(id: "capture.editor.open", title: "编辑", symbol: "pencil"), ActionDescriptor(id: "capture.pin.pin", title: "钉住", symbol: "pin")]
        let history = try await rig.start(faults)
        func copy(_ content: PasteboardSnapshot, after days: Double) async { rig.clock.advance(days: days); rig.feed.copy(content); await rig.tick() }
        await copy(PasteboardSnapshot(text: "测试环境的账号"), after: 0)
        await copy(PasteboardSnapshot(text: "项目周会纪要"), after: 390)
        await copy(PasteboardSnapshot(files: files), after: 14)
        await copy(Rig.image(400, 240), after: 2)
        await copy(PasteboardSnapshot(text: "https://a.example/quote"), after: 1)
        await copy(PasteboardSnapshot(text: "周四前把二期报价发给采购"), after: 1)
        return (rig, history)
    }
    private func opened(_ rig: Rig) async -> HistoryPanelModel {
        Task { try? await rig.bench.run("clipboard.history.open") }
        #expect(await eventually { rig.panel?.model.isLoaded == true })
        let model = rig.panel!.model
        await rig.settle()
        return model
    }
    private func select(_ model: HistoryPanelModel, _ rig: Rig, _ index: Int) async {
        model.select(model.rows[index].id)
        await rig.settle()
    }

    @Test func 面板与预览() async throws {
        let (rig, history) = try await filled()
        for row in try await history.rows([], nil, onlyFavorites: false) where row.title == "项目周会纪要" { try await history.setFavorite(row.id, true) }
        let model = await opened(rig)
        for row in model.rows where row.kind == .image { model.needThumbnail(of: row.id) }
        await rig.settle()
        try panel("默认", model)
        await select(model, rig, 1); try panel("网址", model)
        await select(model, rig, 2); try panel("图片", model)
        model.toggleActions(); try panel("图片动作", model)
        model.toggleActions()
        await select(model, rig, 0)
        model.toggleActions(); try panel("文本动作", model)
        model.toggleActions()
        await select(model, rig, 4)
        model.toggleActions(); try panel("收藏动作", model)
        model.toggleActions()
        _ = rig.missingFiles.paths.withLock { $0.insert(files[1].path) }
        await select(model, rig, 3); try panel("文件缺一个", model)
        model.runSelected(); await rig.settle(); try panel("复制失败-文件", model)
        await select(model, rig, 0)
        rig.feed.board.withLock { $0.refusesWriting = true }
        model.runSelected(); await rig.settle(); try panel("复制失败-写不进", model)
        rig.feed.board.withLock { $0.refusesWriting = false }
        for name in try FileManager.default.contentsOfDirectory(atPath: rig.folder.appending(path: "blobs").path) { try FileManager.default.removeItem(at: rig.folder.appending(path: "blobs/\(name)")) }
        await select(model, rig, 2)
        model.runSelected(); await rig.settle(); try panel("复制失败-图片", model)
        model.type("没有的"); await rig.settle(); try panel("没有匹配", model)
        rig.panel?.close(); await rig.settle()
    }
    @Test func 面板的状态() async throws {
        let (rig, history) = try await filled()
        let model = await opened(rig)
        for row in model.rows where row.kind == .image { model.needThumbnail(of: row.id) }
        await rig.settle()
        try history.setPaused(true, from: .menu); await rig.settle(); try panel("已暂停", model)
        try history.setPaused(false, from: .menu)
        rig.feed.board.withLock { $0.access = .denied }; history.refresh(); await rig.settle(); try panel("无权读取", model)
        rig.panel?.close(); await rig.settle()
    }
    @Test(arguments: [true, false]) func 磁盘不够(isFull: Bool) async throws {
        let rig = try Rig(), history = try await rig.start(StoreFaults(commit: { () throws(StoreError) in if isFull { throw .full } }))
        rig.disk.free = isFull ? nil : 0
        await rig.copy("测试环境的账号")
        let context = rig.bench.settingsContext(for: Rig.id), model = HistoryPanelModel(history), settings = HistorySettingsModel(context)
        model.open(); settings.appear()
        #expect(await eventually { model.isLoaded && model.warning == (isFull ? .diskFull : .diskLow) })
        await rig.settle()
        try panel(isFull ? "磁盘已满" : "磁盘不足", model)
        try section(isFull ? "磁盘已满" : "磁盘不足", settings, context)
        model.close(); await rig.settle(); context.close()
    }
    @Test func 空的与读不出来() async throws {
        let rig = try Rig(); _ = try await rig.start()
        let model = await opened(rig)
        try panel("没有记录", model)
        rig.panel?.close(); await rig.settle()
        let broken = try Rig()
        let folder = try broken.fakes.folders.make(.content, for: Rig.id)
        try Data("乱的".utf8).write(to: folder.appending(path: "history.sqlite"))
        let history = try broken.make()
        _ = try? await history.begin()
        let context = broken.bench.settingsContext(for: Rig.id), lost = HistoryPanelModel(history), settings = HistorySettingsModel(context)
        lost.open(); settings.appear()
        #expect(await eventually { lost.empty == .unreadable && settings.state == .unreadable })
        await broken.settle()
        try panel("读不出来", lost)
        try section("读不出来", settings, context)
        lost.close(); await broken.settle(); context.close()
    }
    @Test func 设置区() async throws {
        let (rig, history) = try await filled()
        let context = rig.bench.settingsContext(for: Rig.id), model = HistorySettingsModel(context)
        model.appear()
        #expect(await eventually { model.usage?.count == 6 })
        await rig.settle()
        try section("默认", model, context)
        try section("最窄", model, context, width: 394)
        model.split(); try section("按类型", model, context)
        try section("按类型-最窄", model, context, width: 394)
        try history.setPaused(true, from: .menu); model.reload(); await rig.settle(); try section("已暂停", model, context)
        rig.feed.board.withLock { $0.access = .denied }; history.refresh(); model.reload(); await rig.settle(); try section("无权读取", model, context)
        context.close()
        try await rig.bench.runtime.disable([Rig.id])
        let closed = rig.bench.settingsContext(for: Rig.id), off = HistorySettingsModel(closed)
        off.appear()
        #expect(await eventually { off.usage != nil })
        try section("关着", off, closed)
        try section("关着-最窄", off, closed, width: 394)
        closed.close()
    }
    @Test func 设置区_最大的档() async throws {
        let rig = try Rig { $0.policy = Policy(keep: nil, count: 10_000, megabytes: 20 << 10) }
        _ = try await rig.start()
        let context = rig.bench.settingsContext(for: Rig.id), model = HistorySettingsModel(context)
        model.appear(); await rig.settle()
        try section("最大档", model, context)
        try section("最大档-最窄", model, context, width: 394)
        context.close()
    }
    @Test func 清理面板与没清理完() async throws {
        var policy = Self.forever(); policy[.image] = 30
        let faults = StoreFaults(commit: { () throws(StoreError) in throw .full })
        let rig = try await Rig.stocked([Stock(count: 1200, favorites: 1), Stock(kind: .image, count: 2, each: 1 << 20), Stock(kind: .files, count: 1)], policy)
        _ = try await rig.start(faults); await rig.settle()
        let context = rig.bench.settingsContext(for: Rig.id), model = HistorySettingsModel(context)
        model.appear()
        #expect(await eventually { model.usage != nil })
        model.openCleanup()
        let first = try #require(model.cleaner)
        func sheet(_ name: String, _ cleaner: CleanupModel) throws {
            try draw("清理-\(name)") { Offscreen.host(CleanupSheet(model: cleaner, hasFavorites: true, delete: {}, cancel: {})) }
        }
        try sheet("没有勾", first)
        first.cleanup.kinds = [.text, .files]
        #expect(await eventually { first.plan != nil })
        try sheet("有符合的", first)
        first.cleanup.olderThanDays = 365; first.cleanup.largerThanMegabytes = 50
        #expect(await eventually { first.plan != nil })
        try sheet("没有符合的", first)
        first.cleanup.olderThanDays = nil; first.cleanup.largerThanMegabytes = nil; first.cleanup.kinds = [.text]
        #expect(await eventually { first.plan != nil })
        model.clean()
        #expect(await eventually { model.failure != nil && model.progress == nil })
        await rig.settle()
        try section("没清理完", model, context)
        try section("没清理完-最窄", model, context, width: 394)
        context.close()
    }
    @Test func 清单() async throws {
        let manifest = HistoryComponent.manifest
        var words = [manifest.title, manifest.summary, manifest.background].compactMap(\.self) + manifest.storedData + manifest.data.map(\.title) + Array(manifest.scopeTitles.values)
        words += manifest.actions.flatMap { [$0.title] + [$0.failureTitle].compactMap(\.self) }
        // 运行时的几句：停着的、占着的、提示。
        let (rig, history) = try await filled()
        func collect() { for one in history.activities { words += [one.title, one.detail ?? ""] }; for one in history.holdings { words += [one.title, one.detail ?? ""] } }
        collect()
        _ = try? await history.perform(Invocation(action: "clipboard.history.pause", source: .hotkey)); collect()
        _ = try? await history.perform(Invocation(action: "clipboard.history.resume", source: .hotkey))
        words += rig.fakes.notices.shown.flatMap { [$0.title, $0.detail, $0.button].compactMap(\.self) }
        words += [Copying.Refusal.imageUnreadable, .filesMissing(1), .filesMissing(3), .notWritten].map(\.text)
        words += [StoreError.unreadable, .full, .failed].map { if case .failed(_, let text) = $0.shown { text } else { "" } }
        // 取字的是模块自己，这里给一句现成的：清单只为看句子怎么接。
        let failed = Words.language == .en ? "Couldn’t Clean Up" : "没有清理"
        words += [ActionError.disabled(Rig.id), .stale, StoreError.unreadable.shown].compactMap { HistorySettingsModel.sentence($0, failed) }
        // 询问。
        let asked = [Policy(), Policy(keep: 30, count: 10_000, megabytes: 1024), Policy(keep: nil, count: nil, megabytes: nil), Policy(count: nil), Policy(megabytes: nil), policyByKind]
        var questions = asked.map { HistoryConsent.question($0, count: 0) } + [HistoryConsent.question(Policy(), count: 1), HistoryConsent.question(policyByKind, count: 1280)]
        let prompts = rig.fakes.prompts.service(for: rig.bench.ledger.hostLease().0)
        for summary in [HistorySummary(count: 128, bytes: 1, favorites: 6), HistorySummary(count: 1, bytes: 1, favorites: 1), HistorySummary(isUnreadable: true), nil] { _ = await HistoryQuestions.clear(summary, prompts) }
        for (limit, kind) in [(RowText.days(7), nil), (RowText.days(30), HistoryKind.text), (RowText.days(1), .url), (RowText.days(90), .image), (RowText.days(365), .files), (RowText.count(500), nil), (RowText.capacity(200), nil)] as [(String, HistoryKind?)] {
            _ = await HistoryQuestions.lower(to: limit, of: kind, .init(removed: limit == RowText.days(7) ? 1 : 1200, favoritesExceed: limit == RowText.capacity(200)), prompts)
        }
        questions += rig.fakes.prompts.asked
        for question in questions {
            words += [question.title, question.detail ?? "", question.choice?.label ?? ""] + question.rows.flatMap { [$0.title, $0.text] } + question.buttons.map(\.title) + (question.choice?.options.map(\.title) ?? [])
        }
        words += Policy.days.map(RowText.days) + Policy.counts.map(RowText.countStep) + [RowText.count(1), RowText.count(12_480), RowText.amount(Usage(kinds: [.text: Quota.Sum(count: 2, bytes: 1)], bytes: 42 << 20))]
        var seen: Set<String> = []
        words = words.filter { !$0.isEmpty && seen.insert($0).inserted }
        let half = (words.count + 1) / 2
        try draw("清单") {
            Offscreen.host(HStack(alignment: .top, spacing: 16) {
                ForEach(0..<2, id: \.self) { column in
                    VStack(alignment: .leading, spacing: 4) { ForEach(Array(words.dropFirst(column * half).prefix(half).enumerated()), id: \.offset) { Text(verbatim: $0.element) } }.frame(width: 560, alignment: .leading)
                }
            }.padding(16))
        }
        try await rig.bench.runtime.disable([Rig.id])
    }
    private var policyByKind: Policy { var policy = Policy(); policy[.image] = 30; return policy }
}
