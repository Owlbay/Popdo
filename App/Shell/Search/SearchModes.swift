import AppWords
import Contracts
import Observation

/// 面板的一个模式。编号存进偏好，发布后不改；没存过时照这里的次序。
enum SearchMode: String, CaseIterable {
    case apps, files, folders, commands, all

    var title: String { switch self { case .apps: tr("应用"); case .files: tr("文件"); case .folders: tr("文件夹"); case .commands: tr("命令"); case .all: tr("全部") } }
    /// 输入框里还没写字时的占位文字。
    var placeholder: String { switch self { case .apps: tr("搜索应用"); case .files: tr("搜索文件"); case .folders: tr("搜索文件夹"); case .commands: tr("搜索命令"); case .all: tr("搜索") } }
}

/// 存下来的选择。两项都可以没有，没有就用默认。
struct SearchModeChoice: Codable, Equatable {
    /// 五个的次序。缺的补在末尾，不认识的原样留着。
    var order: [String]?
    /// 开着的。一个认识的都没有时当作没存过。
    var on: [String]?

    private static let usual: Set<SearchMode> = [.apps, .files]
    /// 五个都在，照次序。
    var modes: [SearchMode] {
        var seen: Set<SearchMode> = []
        return ((order ?? []).compactMap(SearchMode.init) + SearchMode.allCases).filter { seen.insert($0).inserted }
    }
    var enabled: Set<SearchMode> {
        let known = Set((on ?? []).compactMap(SearchMode.init))
        return known.isEmpty ? Self.usual : known
    }
    /// 开着的，照次序。
    var listed: [SearchMode] { modes.filter(enabled.contains) }
    /// 一个模式列哪几类；`nil` 是全部。「文件夹」没单独打开时并进「文件」。
    func categories(of mode: SearchMode) -> Set<SearchCategory>? {
        switch mode {
        case .apps: [.apps]
        case .files: enabled.contains(.folders) ? [.files] : [.folders, .files]
        case .folders: [.folders]
        case .commands: [.commands]
        case .all: nil
        }
    }

    /// 换成这个次序。不认识的留在原来的位置上，只在认识的几处里换。
    mutating func arrange(_ new: [SearchMode]) {
        var rest = SearchModeChoice(order: new.map(\.rawValue)).modes[...], seen: Set<SearchMode> = []
        order = (order ?? []).filter { raw in SearchMode(rawValue: raw).map { seen.insert($0).inserted } ?? true }.map { SearchMode(rawValue: $0) == nil ? $0 : rest.removeFirst().rawValue }
        order! += rest.map(\.rawValue)
    }
    /// 最后一个开着的关不掉。
    mutating func turn(_ mode: SearchMode, on isOn: Bool) {
        var new = enabled
        if isOn { new.insert(mode) } else { new.remove(mode) }
        guard !new.isEmpty else { return }
        on = SearchMode.allCases.filter(new.contains).map(\.rawValue) + (on ?? []).filter { SearchMode(rawValue: $0) == nil }
    }
}

/// 面板用哪几个模式、什么次序。存在宿主偏好里，面板每次打开读一次。
@MainActor @Observable final class SearchModes {
    private(set) var choice: SearchModeChoice
    private let preferences: any Preferences

    init(preferences: any Preferences) {
        self.preferences = preferences
        choice = (try? preferences.load(SearchModeChoice.self) { _, _ in throw ActionError.stale }) ?? SearchModeChoice()
    }
    /// 改了马上存。
    func change(_ body: (inout SearchModeChoice) -> Void) {
        body(&choice)
        try? preferences.save(choice)
    }
}
