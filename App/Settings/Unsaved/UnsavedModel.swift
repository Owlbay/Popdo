import AppWords
import Contracts
import Foundation
import Observation
import PluginRuntime

/// 为什么要处理未保存内容。发起方在动手前记下，运行时不知道是哪一种。
enum UnsavedOccasion: Equatable {
    /// 关闭一个功能或组件，参数是它的名称。
    case closing(String)
    case quitting

    func title(remaining: Int) -> String {
        switch self {
        case .closing(let name): remaining == 0 ? tr("可以关闭\(name.spacedInside)了") : tr("关闭\(name.spacedInside)前，处理 \(remaining) 项未保存内容")
        case .quitting: remaining == 0 ? tr("可以退出了") : tr("退出前，处理 \(remaining) 项未保存内容")
        }
    }
    /// 主按钮的字。
    var action: String { switch self { case .closing(let name): tr("关闭\(name.spacedBefore)"); case .quitting: tr("退出") } }
}

/// 逐项处理未保存内容（PLG-03）。「放弃」在这里只是标记，真正丢弃由运行时在全部处理完之后做，因此取消能回到原状。
@MainActor @Observable final class UnsavedModel {
    struct Row: Identifiable {
        let component: ComponentID, item: UnsavedItem, symbol: String
        fileprivate(set) var isSaved = false, isDiscarded = false
        /// 窗开着时在别处关掉了或又改过，不再是这一项未保存内容。改过的由运行时下一轮再问。
        fileprivate(set) var isGone = false
        /// 上次保存失败的原因。标记放弃再撤销后仍然在。
        fileprivate(set) var failure: String?
        /// 存到了哪里，如「桌面 / 贴图 3.png」。
        fileprivate(set) var location: String?
        var id: ContentVersion { item.id }
        var isSettled: Bool { isSaved || isDiscarded || isGone }
        var detail: String? { isSaved ? location : isGone ? tr("已处理") : isDiscarded ? tr("已标记放弃") : failure ?? item.detail }
    }
    let occasion: UnsavedOccasion
    private(set) var rows: [Row]
    /// 正在进行的保存，含等用户选位置。
    private(set) var saving: Task<Void, Never>?
    /// 收窗，参数为真即按 `decisions` 继续，否则是取消。
    @ObservationIgnored var finish: (Bool) -> Void = { _ in }
    private let explain: (ActionError) -> String, unsaved: (ComponentID) -> [UnsavedItem]

    /// - Parameter unsaved: 组件此刻的未保存项。
    init(_ items: [(component: ComponentID, item: UnsavedItem)], for occasion: UnsavedOccasion, in catalog: Catalog, unsaved: @escaping (ComponentID) -> [UnsavedItem]) {
        self.occasion = occasion; self.unsaved = unsaved
        rows = items.map { entry in
            let own = catalog.component(entry.component)?.symbol ?? ""
            return Row(component: entry.component, item: entry.item, symbol: own.isEmpty ? catalog.plugin(of: entry.component).flatMap(catalog.plugin)?.symbol ?? "" : own)
        }
        explain = { if case .failed(.diskFull, _) = $0 { tr("磁盘已满，没有保存") } else { FailureNotice.text(for: $0, in: catalog) } }
    }

    var title: String { occasion.title(remaining: rows.count { !$0.isSettled }) }
    var isSaving: Bool { saving != nil }
    var isSettled: Bool { rows.allSatisfy(\.isSettled) }
    /// 已保存的也答「保存」：运行时见它不再是未保存就会跳过，不会再存一次。
    var decisions: [ContentVersion: UnsavedDecision] {
        Dictionary(rows.map { ($0.id, $0.isDiscarded ? .discard : .save) }, uniquingKeysWith: { first, _ in first })
    }

    func setDiscarded(_ isDiscarded: Bool, _ id: ContentVersion) {
        guard !isSaving else { return }
        update(id) { if !$0.isSaved, !$0.isGone { $0.isDiscarded = isDiscarded } }
    }
    func discardAll() { rows.forEach { setDiscarded(true, $0.id) } }
    func save(_ id: ContentVersion) { save([id]) }
    func saveAll() { save(rows.map(\.id)) }
    /// 一项存不进去就接着下一项，原因留在它那行；用户取消保存面板则不再弹后面的。
    private func save(_ ids: [ContentVersion]) {
        guard !isSaving else { return }
        saving = Task {
            for id in ids where !Task.isCancelled {
                sync()   // 用户可能已经自己存好或关掉了它，不能再存一次（SES-04）
                guard let row = rows.first(where: { $0.id == id }), !row.isSettled else { continue }
                do throws(ActionError) {
                    try await row.item.save()
                    // 与运行时一致：声称成功却仍是未保存，按失败处理。
                    if pending()[row.component]?.contains(id) == true { throw .failed(.file, tr("「\(row.item.title)」没有保存成功")) }
                    let url = row.item.savedLocation()   // 存完才有值
                    update(id) { $0.isSaved = true; $0.location = url.map(Self.place) }
                } catch .cancelled { break } catch { update(id) { $0.failure = explain(error) } }
            }
            sync()
            saving = nil
        }
    }
    /// 跟上用户在编辑窗口、贴图上自己做的保存与关闭。
    func refresh() { if !isSaving { sync() } }
    func confirm() { refresh(); if isSettled, !isSaving { finish(true) } }
    func cancel() { if !isSaving { finish(false) } }

    private func pending() -> [ComponentID: Set<ContentVersion>] {
        Dictionary(uniqueKeysWithValues: Set(rows.map(\.component)).map { ($0, Set(unsaved($0).map(\.id))) })
    }
    private func sync() {
        let pending = pending()
        for row in rows where !row.isSaved {
            let isGone = pending[row.component]?.contains(row.id) != true
            // 有位置、内容也没再改过，才能说是存好了；否则分不清是存好、关掉还是又改了。
            let url = isGone && row.id.isCurrent ? row.item.savedLocation() : nil
            if let url { update(row.id) { $0.isSaved = true; $0.isDiscarded = false; $0.location = Self.place(url) } }
            else if row.isGone != isGone { update(row.id) { $0.isGone = isGone } }
        }
    }
    private func update(_ id: ContentVersion, _ change: (inout Row) -> Void) {
        if let index = rows.firstIndex(where: { $0.id == id }) { change(&rows[index]) }
    }
    private static func place(_ url: URL) -> String {
        "\(FileManager.default.displayName(atPath: url.deletingLastPathComponent().path)) / \(url.lastPathComponent)"
    }
}
