import ActivityLedger
import AppKit
import Contracts
import Foundation
@testable import MacToolkit
import PluginRuntime
import SwiftUI
import Testing

/// 三类数据都有。清除走宿主的，恢复是自己的动作。
@MainActor private final class Films: Component {
    nonisolated static let manifest = ComponentManifest(id: "keep.films", title: "视频", enabledByDefault: true, actions: [
        ActionDescriptor(id: "keep.recover", title: "恢复…", entries: [.settings], failureTitle: "没有恢复"), ActionDescriptor(id: "keep.take", title: "拍"),
        ActionDescriptor(id: "keep.roll", title: "录", controls: [.finish], effects: [.startsLiveCapture]), ActionDescriptor(id: "keep.scan", title: "扫"),
    ], data: [DataDeclaration(kind: .content, title: "视频"), DataDeclaration(kind: .cache, title: "缩略图缓存"), DataDeclaration(kind: .recovery, title: "没录完的视频", recover: "keep.recover")])
    static var created = 0, recovered = 0, stopped = 0, error: ActionError?, work: () -> Void = {}, killed = 0
    private var finish: (() -> Void)?, scan: Hold?
    private let owner: Owner
    init(context: ComponentContext) throws(ActionError) { owner = context.owner; Self.created += 1 }
    func control(_ control: SessionControl, session: InvocationID) { finish?() }
    func perform(_ call: Invocation) async throws(ActionError) -> Content {
        if call.action == "keep.roll" {
            let (stream, out) = AsyncStream<Void>.makeStream()
            finish = { out.finish() }
            call.report(SessionStatus("录制中"))
            for await _ in stream {}
            if Task.isCancelled { Self.killed += 1; throw .cancelled }
            return .empty
        }
        if call.action == "keep.scan" { scan = owner.ledger.hold(label: "后台", for: owner); return .empty }
        if call.action == "keep.recover" { Self.recovered += 1; if let error = Self.error { throw error } } else { Self.work() }
        return .empty
    }
    func shutdown() async throws(ActionError) { scan = nil; Self.stopped += 1 }
}
/// 自己写了清除动作，要问什么、留下什么由它定。
@MainActor private final class Clips: Component {
    nonisolated static let manifest = ComponentManifest(id: "keep.clips", title: "历史", enabledByDefault: true, actions: [
        ActionDescriptor(id: "keep.clear", title: "清除…", entries: [.settings]),
    ], data: [DataDeclaration(kind: .content, title: "剪贴板历史", clear: "keep.clear")])
    static var cleared = 0
    init(context: ComponentContext) throws(ActionError) {}
    func perform(_ call: Invocation) async throws(ActionError) -> Content { Self.cleared += 1; return .empty }
    func shutdown() async throws(ActionError) {}
}
/// 清除动作用不了：不收设置的入口。
@MainActor private final class Odd: Component {
    nonisolated static let manifest = ComponentManifest(id: "keep.odd", title: "怪的", enabledByDefault: true, actions: [ActionDescriptor(id: "keep.odd.clear", title: "清")],
                                                         data: [DataDeclaration(kind: .content, title: "怪的", clear: "keep.odd.clear")])
    init(context: ComponentContext) throws(ActionError) {}
    func perform(_ call: Invocation) async throws(ActionError) -> Content { Issue.record("不该发起"); return .empty }
    func shutdown() async throws(ActionError) {}
}

/// 不显示任何窗口，数据都在临时目录里。
@MainActor @Suite(.serialized) final class 占用空间组 {
    private let folder = temporaryFolder(), desk = FakeDesk()
    private var asked: [String] = [], answer = NSApplication.ModalResponse.alertFirstButtonReturn
    init() { Films.created = 0; Films.recovered = 0; Films.stopped = 0; Films.error = nil; Films.work = {}; Films.killed = 0; Clips.cleared = 0; desk.windows = { [] }; desk.isActive = false }
    deinit { try? FileManager.default.removeItem(at: folder) }

    private func launch(recovering: Bool = false) throws -> (app: Composition, model: StorageModel) {
        let registrations = [Registration.hostDialogs, .hostPermissions, .hostShortcuts, .hostData, .hostSettings,
                             Registration(plugin: "keep", components: [Films.self, Clips.self, Odd.self])]
        let app = Composition(shell: RecordingShell(), recovering: recovering, defaults: try #require(UserDefaults(suiteName: folder.appending(path: "defaults").path)),
                              dataFolder: folder.appending(path: "Data"), permissions: NoPermissions(), focus: desk.focus, registrations: registrations,
                              plugins: Composition.plugins(from: [PluginManifest(id: "keep", title: "存", symbol: "tray", components: [])], registrations))
        app.dialogs.present = { [unowned self] alert, _ in asked.append(alert.messageText); return answer }
        app.pluginCenter.start()
        return (app, StorageModel(features: app.pluginCenter, center: app.center))
    }
    private func write(_ count: Int, _ id: ComponentID, _ kind: DataClass, _ app: Composition) throws {
        try Data(count: count).write(to: app.data.directory(for: id, kind: kind).appending(path: "x"))
    }
    private func size(_ id: ComponentID, _ kind: DataClass, _ app: Composition) async -> Int { await app.data.usage(of: id)[kind] ?? 0 }
    private func row(_ title: String, _ model: StorageModel) throws -> StorageRow { try #require(model.rows.first { $0.title == title }, "没有「\(title)」") }

    @Test func 一类一行_没数据的不列_打开不创建实例() async throws {
        let (app, model) = try launch(); defer { app.pluginCenter.stop(); model.stop() }
        try write(10, "keep.films", .content, app); try write(20, "keep.films", .cache, app); try write(30, "keep.films", .recovery, app)
        #expect(model.rows.isEmpty)
        model.start()
        #expect(await eventually { model.rows.count == 3 && model.usage.count == 3 })
        #expect(model.rows.map(\.title) == ["视频", "缩略图缓存", "没录完的视频"] && model.rows.map(\.bytes) == [10, 20, 30])
        #expect(model.rows.map(\.label) == ["清除…", "清除", "恢复…"] && model.rows.allSatisfy { $0.symbol == "tray" && !model.isDisabled($0) })
        #expect(Films.created == 0)
    }

    @Test func 红字看种类_换了字也一样() throws {
        let catalog = Catalog(host: HostComponent.manifest, plugins: [PluginManifest(id: "keep", title: "存", components: [Films.manifest])])
        let rows = StorageSnapshot.rows(usage: ["keep.films": [.content: 1, .cache: 1, .recovery: 1]], enabled: [], catalog: catalog)
        /// 画出来的字里有没有明显偏红的点。
        func isRed(_ row: StorageRow) throws -> Bool {
            let page = Offstage(StorageButtonLabel(row: row, isDisabled: false).padding(4).background(.white), width: 120)
            let image = try #require(page.view.bitmapImageRepForCachingDisplay(in: page.view.bounds))
            page.view.cacheDisplay(in: page.view.bounds, to: image)
            return (0..<image.pixelsWide).contains { x in
                (0..<image.pixelsHigh).contains { image.colorAt(x: x, y: $0)?.usingColorSpace(.sRGB).map { $0.redComponent - $0.blueComponent > 0.4 } == true }
            }
        }
        #expect(rows.map(\.label) == ["清除…", "清除", "恢复…"])
        #expect(try rows.map(isRed) == [true, false, false])
        let renamed = zip(rows, ["Clear…", "清除…", "清除…"]).map { row, label in var row = row; row.label = label; return row }
        #expect(try renamed.map(isRed) == [true, false, false])
    }

    @Test func 三类操作各管各的_清缓存不问_删内容要问_片段谁都不碰() async throws {
        let (app, model) = try launch(); defer { app.pluginCenter.stop(); model.stop() }
        try write(10, "keep.films", .content, app); try write(20, "keep.films", .cache, app); try write(30, "keep.films", .recovery, app)
        let preferences = app.vault.preferences("keep.films", version: 1)
        try preferences.save(5)
        model.start(); #expect(await eventually { model.rows.count == 3 })

        await model.press(try row("缩略图缓存", model))
        #expect(asked.isEmpty && app.runtime.isOn("keep.films") && app.vault.hasSaved("keep.films"))
        #expect(await size("keep.films", .content, app) == 10)
        #expect(await size("keep.films", .cache, app) == 0)
        #expect(await size("keep.films", .recovery, app) == 30)
        #expect(await eventually { model.rows.map(\.title) == ["视频", "没录完的视频"] })

        await app.pluginCenter.resetPreferences("keep.films")
        #expect(asked == ["重置「视频」的设置？"] && !app.vault.hasSaved("keep.films"))
        #expect(await size("keep.films", .content, app) == 10)
        #expect(await size("keep.films", .recovery, app) == 30)

        try preferences.save(5); answer = .alertSecondButtonReturn
        await model.press(try row("视频", model))
        #expect(asked.last == "清除「视频」的数据？" && app.runtime.isOn("keep.films"))
        #expect(await size("keep.films", .content, app) == 10)
        answer = .alertFirstButtonReturn
        await model.press(try row("视频", model))
        #expect(await size("keep.films", .content, app) == 0)
        #expect(await size("keep.films", .recovery, app) == 30)
        #expect(app.vault.hasSaved("keep.films") && asked.count == 3)
        #expect(await eventually { model.rows.map(\.title) == ["没录完的视频"] })
    }

    @Test func 会话在跑时清不了缓存_不中断也不删_结束后又能清() async throws {
        let (app, model) = try launch(); defer { app.pluginCenter.stop(); model.stop() }
        try write(10, "keep.films", .content, app); try write(20, "keep.films", .cache, app)
        model.start(); #expect(await eventually { model.rows.count == 2 })
        let call = Invocation(action: "keep.roll", source: .menu), task = try app.center.start(call)
        #expect(await eventually { app.center.sessions.first?.status != nil })
        let cache = try row("缩略图缓存", model)
        #expect(try model.isDisabled(cache) && !model.isDisabled(row("视频", model)))   // 删内容会先问，照常可用
        await model.press(cache)                                                      // 停用之前就按下去的
        #expect(app.center.sessions.map(\.id) == [call.id] && Films.killed == 0 && Films.stopped == 0 && asked.isEmpty)
        #expect(await size("keep.films", .cache, app) == 20)

        app.center.control(.finish, session: call.id)
        _ = try await task.value.get()
        #expect(!model.isDisabled(cache))
        await model.press(cache)
        #expect(await size("keep.films", .cache, app) == 0)
        #expect(await size("keep.films", .content, app) == 10)
        #expect(Films.stopped == 1 && asked.isEmpty)
    }

    @Test func 等维护退出时才开始的会话_也不中断() async throws {
        let (app, model) = try launch(); defer { app.pluginCenter.stop(); model.stop() }
        try write(20, "keep.films", .cache, app)
        model.start(); #expect(await eventually { model.rows.count == 1 })
        app.pluginCenter.wiring.settle = { _ in
            _ = try? app.center.start(Invocation(action: "keep.roll", source: .menu))
            return await eventually { app.center.sessions.first?.status != nil }
        }
        await model.press(try row("缩略图缓存", model))
        #expect(app.center.sessions.count == 1 && Films.killed == 0 && asked.isEmpty)
        #expect(await size("keep.films", .cache, app) == 20)
        app.center.sessions.forEach { app.center.control(.finish, session: $0.id) }
        #expect(await eventually { app.center.sessions.isEmpty })
    }

    @Test func 只有后台占用时缓存照样能清() async throws {
        let (app, model) = try launch(); defer { app.pluginCenter.stop(); model.stop() }
        try write(20, "keep.films", .cache, app)
        model.start(); #expect(await eventually { model.rows.count == 1 })
        _ = try await app.center.start(Invocation(action: "keep.scan", source: .menu)).value.get()
        #expect(app.pluginCenter.isActive(try #require(app.pluginCenter.row("keep.films"))))
        #expect(try !model.isDisabled(row("缩略图缓存", model)))
        await model.press(try row("缩略图缓存", model))
        #expect(await size("keep.films", .cache, app) == 0)
        #expect(Films.stopped == 1 && asked.isEmpty)
    }

    @Test func 恢复片段_开着直接发起_关着先开启_失败说明原因() async throws {
        let (app, model) = try launch(); defer { app.pluginCenter.stop(); model.stop() }
        try write(30, "keep.films", .recovery, app)
        model.start(); #expect(await eventually { model.rows.count == 1 })
        await model.press(model.rows[0])
        #expect(Films.recovered == 1 && asked.isEmpty)
        await app.pluginCenter.setComponent("keep.films", on: false)
        #expect(model.rows[0].button == .enableThenAction("keep.films", "keep.recover") && !model.isDisabled(model.rows[0]))
        Films.error = .failed(.file, "片段读不出来")
        await model.press(model.rows[0])
        #expect(app.runtime.isOn("keep.films") && Films.recovered == 2 && asked == ["没有恢复"] && model.acting.isEmpty)
        #expect(await size("keep.films", .recovery, app) == 30)
    }

    @Test func 有自己清除动作的_由它问_用不了的退回宿主的() async throws {
        let (app, model) = try launch(); defer { app.pluginCenter.stop(); model.stop() }
        try write(10, "keep.clips", .content, app); try write(10, "keep.odd", .content, app)
        model.start(); #expect(await eventually { model.rows.count == 2 })
        await model.press(try row("剪贴板历史", model))
        #expect(Clips.cleared == 1 && asked.isEmpty)
        #expect(await size("keep.clips", .content, app) == 10)                       // 删什么由它定，宿主不动
        #expect(try row("怪的", model).button == .eraseContent("keep.odd"))
        await model.press(try row("怪的", model))
        #expect(asked == ["清除「怪的」的数据？"])
        #expect(await size("keep.odd", .content, app) == 0)
        #expect(await size("keep.clips", .content, app) == 10)
    }

    @Test func 恢复模式下恢复点不了_清除照样能用() async throws {
        let (app, model) = try launch(recovering: true); defer { app.pluginCenter.stop(); model.stop() }
        try write(10, "keep.films", .cache, app); try write(30, "keep.films", .recovery, app)
        model.start(); #expect(await eventually { model.rows.count == 2 })
        #expect(try model.isDisabled(row("没录完的视频", model)) && !model.isDisabled(row("缩略图缓存", model)))
        await model.press(try row("缩略图缓存", model))
        #expect(await size("keep.films", .cache, app) == 0)
        #expect(Films.created == 0)
    }

    @Test func 动作结束或开关变了才重量_停下之后都不量() async throws {
        let (app, model) = try launch(); defer { app.pluginCenter.stop() }
        func take(_ count: Int) async throws {
            let file = try app.data.directory(for: "keep.films", kind: .content).appending(path: "x")
            Films.work = { try? Data(count: count).write(to: file) }
            _ = try await app.center.start(Invocation(action: "keep.take", source: .menu)).value.get()
        }
        model.start(); #expect(await eventually { model.usage.count == 3 } && model.rows.isEmpty)
        for count in [5, 6, 7] { try await take(count) }
        #expect(await eventually { model.rows.first?.bytes == 7 })
        try await Task.sleep(for: .milliseconds(50))
        try write(8, "keep.films", .content, app); app.center.changes.send()          // 只是进度之类的刷新
        try await Task.sleep(for: .milliseconds(50)); #expect(model.rows.first?.bytes == 7)
        await app.pluginCenter.setComponent("keep.films", on: false)
        #expect(await eventually { model.rows.first?.bytes == 8 })
        try await Task.sleep(for: .milliseconds(50))
        await app.pluginCenter.setComponent("keep.films", on: true)
        model.stop()                                                                 // 正在量的那次也不落地
        try write(9, "keep.films", .content, app); try await take(9)
        try await Task.sleep(for: .milliseconds(50)); #expect(model.rows.first?.bytes == 8)
        model.start(); #expect(await eventually { model.rows.first?.bytes == 9 }); model.stop()
    }
}
