import Contracts
import Foundation
import SearchCommon
@testable import SearchIndex
import Testing
import ToolkitTestSupport
import WorkBudget

/// 关着时留下的索引，磁盘缺空间时让出来（LIT-04）。库是真的。
@MainActor @Suite struct 闲置的索引 {
    private let folder = FileManager.default.temporaryDirectory.appending(path: "IdleIndex-\(UUID().uuidString)")
    private let ledger = Ledger(), pressure = FakePressure(), preferences = MemoryPreferences(), changes = ChangeSignal(), center: WorkCenter
    private final class Switch { var isOff = true }
    private let toggle = Switch()
    init() throws {
        center = WorkCenter(pressure: pressure)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try FilesSettings.edit(preferences) { $0.roots = [RootRecord(title: "工作", path: "/工作", volume: "盘", relative: "工作")] }
    }
    private var isThere: Bool { FileManager.default.fileExists(atPath: folder.appending(path: Schema.file).path) }
    private func build() throws { _ = try Schema.open(in: folder) }
    private func follow() { IdleIndex(workload: center.service(for: ledger.host), preferences: preferences, folder: { [folder] in folder }, isOff: { [toggle] in toggle.isOff }).follow(changes) }
    private func room() async -> ActionError? {
        do throws(ActionError) { try await center.service(for: ledger.host).ensureSpace(1 << 20, at: folder); return nil } catch { return error }
    }

    @Test func 缺空间时清掉_平时不碰_不为它听系统压力() async throws {
        try build(); follow()
        let bytes = Int(Schema.bytes(in: folder))
        #expect(center.reclaimableBytes(.disk) == bytes && bytes > 0 && pressure.observerCount == 0)
        #expect(await room() == nil && isThere)   // 够用就不动
        pressure.setFree(0)
        #expect(await room() == .failed(.diskFull, "磁盘空间不足"))
        #expect(!isThere && Schema.bytes(in: folder) == 0 && ledger.entries().isEmpty)
        // 重新开启、又关上，新的一份照样算。
        try build(); changes.send()
        #expect(center.reclaimableBytes(.disk) > 0 && ledger.entries().map(\.label) == ["目录索引"])
        #expect(center.reclaim(.disk) > 0 && !isThere)   // 在主线程上来要也不会锁住
    }
    /// 登记以后才开启、才暂停的，动手前再看一眼。
    @Test(arguments: [false, true]) func 开着或停在暂停的不清_哪怕登记过(_ isPaused: Bool) async throws {
        try build(); follow()
        if isPaused { try FilesSettings.edit(preferences) { $0.roots[0].isPaused = true } } else { toggle.isOff = false }
        pressure.setFree(0)
        #expect(await room() != nil && isThere)
        changes.send()
        #expect(center.reclaimableBytes(.disk) == 0 && ledger.entries().isEmpty)
        if isPaused { try FilesSettings.edit(preferences) { $0.roots[0].isPaused = false } } else { toggle.isOff = true }
        changes.send()
        #expect(await room() != nil && !isThere)
    }
    @Test func 没有索引就什么都不登记() {
        follow()
        #expect(center.reclaimableBytes(.disk) == 0 && ledger.entries().isEmpty)
    }
}
