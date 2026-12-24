import Contracts
import Foundation
import TranslateCommon

/// 文字翻译。每份内容一扇窗，窗口就绪即返回；翻译由各引擎组件做，这里一个都不认识。
public final class TranslatePanelComponent: Component {
    public nonisolated static let manifest = ComponentManifest(
        id: "translate.panel", title: "翻译", enabledByDefault: true,
        actions: [
            // `effects` 为空是有意的：它只开窗，外发要等用户在窗里点「发送…」。系统选词、拖入这两个外部入口因此才进得来。
            ActionDescriptor(id: "translate.text", title: "文字翻译", aliases: ["翻译", "翻译所选文字", "作为原文翻译"], symbol: "translate",
                             accepts: [.empty, .text, .lines], followsSource: true, entries: [.menu, .search, .hotkey, .service, .intake, .resultPanel],
                             requires: [.translateEngine], failureTitle: "没有翻译",
                             entryTitles: [.intake: "作为原文翻译", .service: "翻译所选文字"]),
            .fixedKey("translate.key.run", "翻译", in: .translatePanel, KeyCombo(36, .command)),
        ],
        optional: [Capability.handoff.id, Capability.clipboard.id, Capability.preferences.id, Capability.translationDirectory.id, Capability.routePreference.id, Capability.reveal.id],
        symbol: "translate", isShared: true)

    private struct Panel { let model: PanelModel, surface: any PanelSurface }
    private let tools: PanelModel.Tools, preferences: (any Preferences)?
    /// 最近用过的在最后。
    private var panels: [Panel] = []
    /// 已关的窗里还没停下的任务，停用要连它们一起等。
    private var leaving: [ObjectIdentifier: Task<Void, Never>] = [:]
    /// 开一扇窗。测试换成只记录、不显示的。
    var present: @MainActor (PanelModel, _ size: CGSize, _ cascade: Int, PanelEvents) -> any PanelSurface = { model, size, cascade, events in
        let controller = PanelController(model, size: size, events: events)
        controller.show(cascade: cascade)
        return controller
    }

    public init(context: ComponentContext) throws(ActionError) {
        preferences = try? context.service(.preferences)
        tools = .init(owner: context.owner, directory: try? context.service(.translationDirectory), preference: try? context.service(.routePreference),
                      clipboard: try? context.service(.clipboard), handoff: try? context.service(.handoff), reveal: try? context.service(.reveal))
    }

    public func perform(_ call: Invocation) async throws(ActionError) -> Content {
        // 空手来的回到刚才那扇；带着内容来的总是另开，不动别的窗里的字。
        if case .empty = call.input, let last = panels.last { last.surface.bringForward(); return .empty }
        let saved = PanelPreferences.load(preferences), model = PanelModel(call.input, following: call.version, target: saved.target ?? Languages.system(), tools: tools), id = ObjectIdentifier(model)
        let surface = present(model, saved.windowSize, panels.count, PanelEvents(
            onFront: { [weak self] in self?.bringLast(id) },
            onResize: { [weak self] size in PanelPreferences.update(self?.preferences) { $0.size = [size.width, size.height] } },
            onClose: { [weak self] in self?.retire(id) }))
        model.stage = surface
        panels.append(Panel(model: model, surface: surface))
        model.begin()
        return .empty
    }
    private func bringLast(_ id: ObjectIdentifier) {
        guard let at = panels.firstIndex(where: { ObjectIdentifier($0.model) == id }) else { return }
        panels.append(panels.remove(at: at))
    }
    private func retire(_ id: ObjectIdentifier) {
        guard let at = panels.firstIndex(where: { ObjectIdentifier($0.model) == id }) else { return }
        guard let task = panels.remove(at: at).model.close() else { return }
        leaving[id] = Task { await task.value; leaving[id] = nil }
    }
    public func shutdown() async throws(ActionError) {
        for panel in panels { panel.surface.close() }
        for task in leaving.values { await task.value }
    }
}
