import Foundation

/// 命令搜索的排序（HST-02、APP-03、QCK-04）。纯函数，只看描述，不碰业务实例。
/// 顺序：别名或全名完全相同 → 前缀 → 拼音首字母 → 包含（含插件名、全拼）。同级保持传入顺序。
public enum CommandSearch {
    public static func rank(_ actions: [ActionDescriptor], query: String,
                            pluginTitle: (ActionID) -> String? = { _ in nil }) -> [ActionDescriptor] {
        ranked(actions, query: query, pluginTitle: pluginTitle).map(\.action)
    }
    /// 同上，另给出匹配级别 0 至 3，与 `SearchResult.level` 同一把尺。空输入全部算 0。
    public static func ranked(_ actions: [ActionDescriptor], query: String,
                              pluginTitle: (ActionID) -> String? = { _ in nil }) -> [(action: ActionDescriptor, level: Int)] {
        let needle = fold(query)
        guard !needle.isEmpty else { return actions.map { ($0, 0) } }
        return actions.enumerated().compactMap { index, action -> (Int, Int, ActionDescriptor)? in
            let names = [action.title] + action.aliases
            let extra = pluginTitle(action.id).map { [$0] } ?? []
            guard let level = (names.map { score($0, needle) } + extra.map { score($0, needle) == nil ? nil : 3 })
                .compactMap({ $0 }).min() else { return nil }
            return (level, index, action)
        }.sorted { ($0.0, $0.1) < ($1.0, $1.1) }.map { ($0.2, $0.0) }
    }
    private static func score(_ name: String, _ needle: String) -> Int? {
        let folded = fold(name)
        if folded == needle { return 0 }
        if folded.hasPrefix(needle) { return 1 }
        let syllables = (name.applyingTransform(.toLatin, reverse: false) ?? name)
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).split(separator: " ")
        if syllables.compactMap(\.first).map(String.init).joined().hasPrefix(needle) { return 2 }
        return folded.contains(needle) || syllables.joined().contains(needle) ? 3 : nil
    }
    private static func fold(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespaces)
            .folding(options: [.diacriticInsensitive, .caseInsensitive, .widthInsensitive], locale: nil)
    }
}
