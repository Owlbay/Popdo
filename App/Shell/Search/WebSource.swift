import AppWords
import Contracts
import Look
import SwiftUI

/// 搜网页用哪一个。系统没有公开的办法读出默认搜索引擎，由用户选。编号存进偏好，不改。
enum WebEngine: String, CaseIterable {
    case bing, baidu, google

    var title: String { switch self { case .bing: tr("必应"); case .baidu: tr("百度"); case .google: "Google" } }
    /// 查这几个字的网址。只留字母、数字和四个符号不编码：`&`、`+`、`#` 原样放进去会变成别的意思。
    func url(for query: String) -> URL? {
        let base = switch self { case .bing: "https://www.bing.com/search?q="; case .baidu: "https://www.baidu.com/s?wd="; case .google: "https://www.google.com/search?q=" }
        let plain = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")
        return query.addingPercentEncoding(withAllowedCharacters: plain).flatMap { URL(string: base + $0) }
    }
}

/// 交给浏览器：打开网址、搜网页。只在用户选了以后做，此前什么也不发。
@MainActor @Observable final class WebSearch {
    private struct Choice: Codable { var engine: String? }

    private(set) var engine: WebEngine
    private let preferences: any Preferences, browse: (URL) -> Bool

    /// - Parameter open: 用默认浏览器打开。
    init(preferences: any Preferences, open: @escaping (URL) -> Bool) {
        self.preferences = preferences; browse = open
        let choice = try? preferences.load(Choice.self) { _, _ in throw ActionError.stale }
        engine = choice?.engine.flatMap(WebEngine.init) ?? .bing
    }
    func choose(_ engine: WebEngine) {
        self.engine = engine
        try? preferences.save(Choice(engine: engine.rawValue))
    }
    func open(_ url: URL) throws(ActionError) {
        guard browse(url) else { throw .failed(.external, tr("没能打开浏览器")) }
    }
    /// 搜索功能页最后的一行。偏好是宿主的，上下文用不到。
    var section: SettingsSection {
        SettingsSection(component: "search.files", slot: .page(order: 30)) { _ in AnyView(WebSearchRow(web: self)) }
    }
}

struct WebSearchRow: View {
    let web: WebSearch

    var body: some View {
        CardGroup {
            SettingsRow(.item, tr("搜网页用")) {
                Picker(tr("搜网页用"), selection: Binding(get: { web.engine }, set: web.choose)) { ForEach(WebEngine.allCases, id: \.self) { Text($0.title).tag($0) } }
                    .labelsHidden().fixedSize()
            }
        }
    }
}

/// 网址来源：输入是网址就给一行「打开…」。只看字，不联网，不取网站图标。
@MainActor final class WebSource: SearchSource {
    nonisolated static let id = "web"
    /// 没有名称：不写进占位文字，也不归哪一类，只在「全部」里有。
    let descriptor = SearchSourceDescriptor(id: WebSource.id, title: "", order: 30)
    private let web: WebSearch
    init(_ web: WebSearch) { self.web = web }

    func search(_ request: SearchRequest, target: ScreenTarget?, update: @escaping @MainActor (SearchBatch) -> Void) -> Task<Void, Never>? {
        let typed = request.text.trimmingCharacters(in: .whitespacesAndNewlines)
        update(SearchBatch(items: WholeInput.web(typed).map { url in
            [SearchResult(id: "open", title: tr("打开 \(typed)"), icon: .symbol("arrow.up.right"), origin: tr("网页"), level: 0, actions: [action("open", tr("打开")) { url }])]
        } ?? [], isFinal: true))
        return nil
    }
    /// 没有结果时的「搜网页」。按下时才看选的是哪一个。
    func searchButton(for query: String) -> SearchResult.Action? {
        let words = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return words.isEmpty ? nil : action("host.webSearch", tr("搜网页")) { [web] in web.engine.url(for: words) }
    }
    private func action(_ id: String, _ title: String, _ url: @escaping @MainActor () -> URL?) -> SearchResult.Action {
        .init(id: id, title: title, symbol: "arrow.up.right", failureTitle: tr("没有打开"), effect: .run { [web] () throws(ActionError) in
            guard let url = url() else { throw .failed(.external, tr("没能打开浏览器")) }
            try web.open(url)
        })
    }
}
