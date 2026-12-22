import Contracts
import Foundation
import PluginRuntime
import Testing
import ToolkitTestSupport

@MainActor @Suite(.serialized) struct 偏好存放 {
    let scratch = ScratchDefaults()
    var defaults: UserDefaults { scratch.defaults }
    /// 重新建一个等于重启。
    func vault() -> PreferenceVault { PreferenceVault(defaults: defaults) }
    func load(_ vault: PreferenceVault, _ id: ComponentID = "a", version: Int, migrate: (Int, Data) throws -> Int = { _, _ in throw ActionError.stale }) throws -> Int? {
        try vault.preferences(id, version: version).load(Int.self, migrate: migrate)
    }

    @Test func 升级成功用新值_失败则旧数据原样留着() throws {
        #expect(try load(vault(), version: 1) == nil)
        try vault().preferences("a", version: 1).save(3)
        let old = try #require(defaults.data(forKey: "preferences.a"))
        #expect(try load(vault(), version: 2) { version, data in try JSONDecoder().decode(Int.self, from: data) * 10 + version } == 31)

        let failed = vault()
        #expect(throws: ActionError.self) { try load(failed, version: 2) }
        #expect(failed.damaged == ["a"] && defaults.data(forKey: "preferences.a") == old)
        #expect(try load(vault(), version: 1) == 3)                       // 退回旧版本仍读得出
    }

    @Test func 读不出来的数据_保存新值前先另存_只留最早那份() throws {
        let original = Data("坏的".utf8)
        defaults.set(original, forKey: "preferences.a")
        for value in 1...2 {
            let vault = vault()
            if value == 2 { defaults.set(Data("又坏了".utf8), forKey: "preferences.a") }
            #expect(throws: ActionError.self) { try load(vault, version: 1) }
            try vault.preferences("a", version: 1).save(value)
            #expect(defaults.data(forKey: "preferences-backup.a") == original && vault.damaged.isEmpty)
            #expect(try load(vault, version: 1) == value)
        }
        #expect(vault().hasBackup("a"))                                   // 重启后还知道有一份旧的
    }

    @Test func 更新版本写的数据不猜() throws {
        try vault().preferences("a", version: 5).save(1)
        #expect(throws: ActionError.self) { try load(vault(), version: 4) { _, _ in 0 } }
    }

    @Test func 重置只删这一项和它的备份() throws {
        defaults.set(Data("坏的".utf8), forKey: "preferences.a")
        let vault = vault()
        try vault.preferences("b", version: 1).save(8)
        #expect(throws: ActionError.self) { try load(vault, version: 1) }
        try vault.preferences("a", version: 1).save(1)
        vault.reset("a")
        #expect(!vault.hasSaved("a") && vault.damaged.isEmpty)
        #expect(try load(vault, version: 1) == nil)
        #expect(try load(vault, "b", version: 1) == 8)
    }
}
