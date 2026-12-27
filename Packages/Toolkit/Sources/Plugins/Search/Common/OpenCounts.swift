import Contracts
import Foundation
import Look
import SwiftUI
import Words

/// 从 Popdo 打开过什么、多常打开（规格第 7 节）。只存在本机的偏好里，不记输入过什么。
public struct OpenCounts: Codable, Equatable, Sendable {
    static let limit = 500, longest: TimeInterval = 90 * 86400
    /// 隔这么久没打开，次数只算一半。
    private static let half: TimeInterval = 14 * 86400

    public struct Item: Codable, Equatable, Sendable {
        public var path: String
        /// 应用是包标识，文件是「文件」或「文件夹」。同一位置换了别的，就不算同一个。
        /// 不存文件号：很多应用存盘会用新文件换掉旧的。存过文件号的照样读得出来，对不上，再打开时从头记。
        public var id: String?
        /// 到 `last` 为止、已经衰减过的次数。之后的衰减用到时才算，不用定时器。
        var count: Double
        var last: Date
        func score(_ now: Date) -> Double { count * pow(0.5, age(now) / OpenCounts.half) }
        /// 电脑的时间往回调过，也不能算成负的。
        private func age(_ now: Date) -> TimeInterval { max(0, now.timeIntervalSince(last)) }
        func isExpired(_ now: Date) -> Bool { age(now) >= OpenCounts.longest }
    }
    /// 照打开的先后，刚打开的在最后。
    private(set) var items: [Item] = []
    private var isOff: Bool?
    public init() {}
    /// 它自己读不出来只丢它自己：同一份偏好里还有目录清单、别名。
    public init(from decoder: any Decoder) throws {
        let box = try? decoder.container(keyedBy: CodingKeys.self)
        items = (try? box?.decode([Item].self, forKey: .items)) ?? []
        isOff = try? box?.decode(Bool.self, forKey: .isOff)
    }

    public var isEmpty: Bool { items.isEmpty }
    /// 关掉就停止记录并清掉。
    public var isOn: Bool { get { isOff != true } set { isOff = newValue ? nil : true; if !newValue { clear() } } }
    public mutating func clear() { items = [] }
    /// 打开成功了一次。
    public mutating func add(_ path: String, id: String?, now: Date = .now) {
        guard isOn else { return }
        prune(now)
        var item = Item(path: path, id: id, count: 1, last: now)
        if let old = items.firstIndex(where: { $0.path == path }) {
            if items[old].id == id { item.count += items[old].score(now) }
            items.remove(at: old)
        }
        // 满了就去掉最久没打开的。不能照次数去：新来的次数最少，会永远进不来。
        items.removeFirst(max(0, items.count - Self.limit + 1))
        items.append(item)
    }
    public func hasExpired(_ now: Date = .now) -> Bool { items.contains { $0.isExpired(now) } }
    public mutating func prune(_ now: Date = .now) { items.removeAll { $0.isExpired(now) } }
    /// 每次查询开始时算一次，排序时只查表。
    public func ranks(_ now: Date = .now) -> OpenRanks { OpenRanks(items.filter { !$0.isExpired(now) }, now) }
}

/// 某一刻的打开次数，衰减已经算好。
public struct OpenRanks: Sendable {
    /// 最近打开的在前。
    public let recent: [OpenCounts.Item]
    private let known: [String: (id: String?, score: Double)]
    public init() { recent = []; known = [:] }
    fileprivate init(_ items: [OpenCounts.Item], _ now: Date) {
        recent = items.reversed()
        known = Dictionary(items.map { ($0.path, ($0.id, $0.score(now))) }, uniquingKeysWith: { first, _ in first })
    }
    /// 大的在前；没打开过、位置上已经换了别的是 0。
    public func score(_ path: String, id: @autoclosure () -> String?) -> Double {
        guard !known.isEmpty, let one = known[path], one.id == id() else { return 0 }
        return one.score
    }
}

/// 偏好里带着打开次数的。
public protocol OpenCounting: Codable, Equatable {
    /// 可选：旧版存下的没有它。
    var openCounts: OpenCounts? { get set }
    init()
}
extension OpenCounting {
    public var opens: OpenCounts { get { openCounts ?? OpenCounts() } set { openCounts = newValue == OpenCounts() ? nil : newValue } }
}
extension Preferences {
    /// 只改打开次数。这不是用户动手改设置：整份读不出来时不写，免得拿默认值盖掉目录清单、别名。
    /// - Returns: 改后的整份；没有变化、没存成是 nil。
    public func editOpens<S: OpenCounting>(of _: S.Type, _ change: (inout OpenCounts) -> Void) -> S? {
        guard let old = try? load(S.self, migrate: { _, _ in throw ActionError.stale }) ?? S() else { return nil }
        var new = old
        change(&new.opens)
        guard new != old, (try? save(new)) != nil else { return nil }
        return new
    }
}

/// 「常用的在前」一行（画板 BaseSettingsSearch）。应用与文件各有一行：一个设置区只拿得到自己组件的偏好。
public struct OpenCountsRow: View {
    @Binding private var isOn: Bool
    private let clearLabel: String, isEmpty: Bool, clear: () -> Void
    /// - Parameter clearLabel: 「清除」按钮念什么，旁白靠它分清应用与文件的两个。
    public init(clearLabel: String, isOn: Binding<Bool>, isEmpty: Bool, clear: @escaping () -> Void) { self.clearLabel = clearLabel; _isOn = isOn; self.isEmpty = isEmpty; self.clear = clear }

    public var body: some View {
        SettingsRow(.action, tr("常用的在前"), minHeight: 36) {
            Button(tr("清除"), action: clear).controlSize(.large).disabled(isEmpty).accessibilityLabel(clearLabel)
            Toggle(tr("常用的在前"), isOn: $isOn).labelsHidden().toggleStyle(.switch).controlSize(.small)
        }
        .accessibilityElement(children: .contain).accessibilityLabel(tr("常用的在前"))
    }
}
