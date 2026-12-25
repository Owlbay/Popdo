import Contracts
import Foundation

/// 不记录的应用。名称只供界面显示，判断只看编号。
public struct ExcludedApp: Codable, Hashable, Sendable, Identifiable {
    public var bundleID: String, name: String
    public var id: String { bundleID }
    public init(bundleID: String, name: String) { self.bundleID = bundleID; self.name = name }
}

/// 一份保存策略：四种类型各自保存几天，最多几条、几 MB。没有值就是不限。
struct Policy: Equatable, Sendable {
    /// 1 GB = 1024 MB，1 MB = 1024 × 1024 字节。
    static let days = [1, 7, 30, 90, 365], counts = [100, 500, 1000, 5000, 10000], megabytes = [100, 200, 500, 1024, 5120, 20480]
    /// 旧版各项的最高档。旧库不可能超过它，不知道原来怎么设的时候用它升级，什么都不会删。
    static let formerMaximum = Policy(keep: 30, count: 1000, megabytes: 500)
    /// 六项的存盘名，偏好与库里的策略表同用。
    enum Field: String, CodingKey, CaseIterable {
        case text = "keep_text", url = "keep_url", image = "keep_image", files = "keep_files", count = "max_count", megabytes = "max_megabytes"
    }

    private var text: Int?, url: Int?, image: Int?, files: Int?
    var count: Int?, megabytes: Int?

    /// 四种类型保存一样久。
    init(keep days: Int? = 7, count: Int? = 500, megabytes: Int? = 200) {
        text = days; url = days; image = days; files = days
        self.count = count; self.megabytes = megabytes
    }
    /// 这种类型保存几天。
    subscript(kind: HistoryKind) -> Int? {
        get { switch kind { case .text: text; case .url: url; case .image: image; case .files: files } }
        set { switch kind { case .text: text = newValue; case .url: url = newValue; case .image: image = newValue; case .files: files = newValue } }
    }
    mutating func keepAll(_ days: Int?) { for kind in HistoryKind.allCases { self[kind] = days } }

    var limits: Quota.Limits {
        Quota.Limits(keep: HistoryKind.allCases.reduce(into: [:]) { $0[$1] = self[$1].map { TimeInterval($0) * 86400 } }, count: count, bytes: megabytes.map { $0 << 20 })
    }

    /// 至少有一项比 `old` 紧。全是放宽时，不问也不删。
    func isTighter(than old: Policy) -> Bool { zip(stored, old.stored).contains { $0 != 0 && ($1 == 0 || $0 < $1) } }

    // MARK: 存盘

    /// 不限写成明确的 0，次序同 `Field.allCases`。
    var stored: [Int] { [text, url, image, files, count, megabytes].map { $0 ?? 0 } }
    /// - Parameter read: 缺这一项或不是整数时给 nil。
    init(stored read: (Field) -> Int?) {
        /// 丢了字段不等于不限，不替用户放宽；不在档位上的取最近的档位。
        func value(_ field: Field, _ steps: [Int], _ standard: Int?) -> Int? {
            guard let found = read(field), found >= 0 else { return standard }
            return found == 0 ? nil : steps.min { abs($0 - found) < abs($1 - found) }
        }
        let standard = Policy()
        text = value(.text, Self.days, standard.text); url = value(.url, Self.days, standard.url)
        image = value(.image, Self.days, standard.image); files = value(.files, Self.days, standard.files)
        count = value(.count, Self.counts, standard.count); megabytes = value(.megabytes, Self.megabytes, standard.megabytes)
    }
    var normalized: Self {
        let values = Dictionary(uniqueKeysWithValues: zip(Field.allCases, stored))
        return Self { values[$0] }
    }
}
extension Policy: Codable {
    init(from decoder: any Decoder) throws {
        let box = try decoder.container(keyedBy: Field.self)
        self.init { try? box.decode(Int.self, forKey: $0) }
    }
    func encode(to encoder: any Encoder) throws {
        var box = encoder.container(keyedBy: Field.self)
        for (field, value) in zip(Field.allCases, stored) { try box.encode(value, forKey: field) }
    }
}

struct HistorySettings: Codable, Equatable, Sendable {
    /// 有库时以库里那份为准，这里的只用来建新库。
    var policy = Policy()
    var excluded: [ExcludedApp] = []
    /// 存盘：暂停多半为了避开敏感内容，重启后悄悄恢复比忘了继续更糟。
    var isPaused = false
    /// 「重置设置」会连同意一起清掉，下次开启重新说明；关了再开不重问。
    var consentedAt: Date?

    /// 越界的值收敛到最近的档位。
    var normalized: Self { var copy = self; copy.policy = policy.normalized; return copy }
    var limits: Quota.Limits { policy.limits }
}
extension HistorySettings {
    /// 版本 1：一个保存时间管四种类型，没有「不限」。
    private struct Old: Decodable {
        enum Key: String, CodingKey { case keepDays, maxCount, maxMegabytes, excluded, isPaused, consentedAt }
        var settings = HistorySettings()
        init(from decoder: any Decoder) throws {
            let box = try decoder.container(keyedBy: Key.self)
            settings.policy = Policy { field in
                let key: Key = switch field { case .count: .maxCount; case .megabytes: .maxMegabytes; default: .keepDays }
                return try? box.decode(Int.self, forKey: key)
            }
            settings.excluded = try box.decode([ExcludedApp].self, forKey: .excluded)
            settings.isPaused = try box.decode(Bool.self, forKey: .isPaused)
            settings.consentedAt = try box.decodeIfPresent(Date.self, forKey: .consentedAt)
        }
    }
    /// 版本 1 的偏好，同意时间、暂停、不记录名单都保住。
    static func migrated(from version: Int, _ data: Data) throws -> Self {
        guard version == 1 else { throw ActionError.stale }
        return try JSONDecoder().decode(Old.self, from: data).settings
    }
    init(from decoder: any Decoder) throws {
        let box = try decoder.container(keyedBy: CodingKeys.self)
        policy = (try? box.decode(Policy.self, forKey: .policy)) ?? Policy()
        excluded = try box.decode([ExcludedApp].self, forKey: .excluded)
        isPaused = try box.decode(Bool.self, forKey: .isPaused)
        consentedAt = try box.decodeIfPresent(Date.self, forKey: .consentedAt)
    }
}
