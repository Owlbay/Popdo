import Contracts
import Foundation
import Updates

/// 偏好 `host.updates` 存的样子。每一项都可以没有，不认识的也不管：以后加一项，旧数据照样读得出，不用改版本号。
struct UpdateRecord: Codable, Equatable {
    static let id = ComponentID("host.updates"), version = 1
    var isAutomatic: Bool?, lastSuccess: Date?, lastAttempt: Date?
    /// 装过却打不开、退回来的版本，写成 `0.3.0`。
    var rolledBack: [String]?
    /// 上次查到的新版本。
    var found: Found?
    struct Found: Codable, Equatable {
        struct Files: Codable, Equatable { var archive: URL, manifest: URL, signature: URL, size: Int }
        var version: String, page: URL, files: Files?
    }

    init(_ memory: UpdateMemory) {
        isAutomatic = memory.isAutomatic; lastSuccess = memory.lastSuccess; lastAttempt = memory.lastAttempt
        rolledBack = memory.rolledBack.sorted().map(\.description)
        found = memory.found.map { found in
            Found(version: found.version.description, page: found.page, files: found.files.map { .init(archive: $0.archive, manifest: $0.manifest, signature: $0.signature, size: $0.size) })
        }
    }
    init(from decoder: any Decoder) throws {
        let items = try decoder.container(keyedBy: CodingKeys.self)
        isAutomatic = try items.decodeIfPresent(Bool.self, forKey: .isAutomatic)
        lastSuccess = try items.decodeIfPresent(Date.self, forKey: .lastSuccess); lastAttempt = try items.decodeIfPresent(Date.self, forKey: .lastAttempt)
        rolledBack = try items.decodeIfPresent([String].self, forKey: .rolledBack)
        found = try? items.decodeIfPresent(Found.self, forKey: .found)   // 写坏了只丢这一项，再查一次就有
    }
    /// 没存过「自动检查」的就是关着：还没问过用户。
    var memory: UpdateMemory {
        let found = found.flatMap { found in
            AppVersion(found.version).map { UpdateRelease(version: $0, page: found.page, files: found.files.map { .init(archive: $0.archive, manifest: $0.manifest, signature: $0.signature, size: $0.size) }) }
        }
        return UpdateMemory(isAutomatic: isAutomatic ?? false, lastSuccess: lastSuccess, lastAttempt: lastAttempt, rolledBack: Set((rolledBack ?? []).compactMap(AppVersion.init)), found: found)
    }
}

extension UpdateModel {
    /// 从偏好里读，变了就存回去。读不出来时用默认值，不提示；下次保存时覆盖，原数据由 `PreferenceVault` 另存。
    convenience init(updater: Updater, preferences: any Preferences, canReplace: Bool, now: @escaping () -> Date, install: @escaping UpdateInstaller) {
        let record = try? preferences.load(UpdateRecord.self) { _, _ in throw ActionError.stale }
        self.init(updater: updater, memory: record?.memory ?? UpdateMemory(), canReplace: canReplace, now: now, save: { try? preferences.save(UpdateRecord($0)) }, install: install)
    }
}
