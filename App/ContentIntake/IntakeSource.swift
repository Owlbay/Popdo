import AppWords
import Contracts

/// 不用拖也能交入的两行，以及刚粘贴或拖进来的文字能做的事。
@MainActor final class IntakeSource: SearchSource {
    /// 排在命令后面、应用前面。没有名字：不写进搜索框的占位字。
    let descriptor = SearchSourceDescriptor(id: "intake", title: "", order: 5)
    let model: IntakeModel
    init(_ model: IntakeModel) { self.model = model }

    private static let entries = [
        ActionDescriptor(id: "open", title: name("打开图片…"), aliases: synonyms("打开图片…、选图片"), symbol: "photo"),
        ActionDescriptor(id: "clipboard", title: name("使用剪贴板图片"), aliases: synonyms("粘贴图片"), symbol: "clipboard"),
    ]

    func search(_ request: SearchRequest, target: ScreenTarget?, update: @escaping @MainActor (SearchBatch) -> Void) -> Task<Void, Never>? {
        let center = model.center, origin = center.catalog.host.title
        var items = CommandSearch.ranked(Self.entries, query: request.text).map { entry, level in
            SearchResult(id: entry.id.rawValue, title: entry.title, icon: .symbol(entry.symbol), origin: origin, level: level, actions: [
                .init(id: "run", title: tr("执行"), symbol: entry.symbol, staysOpen: true, effect: .run { [model] in
                    if entry.id == "open" { await model.pick() } else { model.useClipboard() }
                })])
        }
        // 改了一个字就是自己打的了，再改回来也不算。
        if request.text != model.handed { model.handed = nil }
        if let text = model.handed, !text.allSatisfy(\.isWhitespace), case .ready(let actions) = ExternalEntry.answer(for: .text, from: .intake, in: center) {
            items += actions.map { action in
                let plugin = center.catalog.owner(of: action.id).flatMap(center.catalog.plugin(of:)).flatMap(center.catalog.plugin)
                return SearchResult(id: "text.\(action.id)", title: action.entryTitles[.intake] ?? action.title, icon: .symbol(action.symbol), origin: plugin?.title ?? origin,
                                    level: SearchModel.lastLevel, actions: [.init(id: "run", title: tr("执行"), symbol: action.symbol, effect: .run {
                                        _ = try? center.start(Invocation(action: action.id, source: .intake, input: .text(text)))   // 失败由 onFailure 统一提示
                                    })])
            }
        }
        update(SearchBatch(items: items, isFinal: true))
        return nil
    }
}
