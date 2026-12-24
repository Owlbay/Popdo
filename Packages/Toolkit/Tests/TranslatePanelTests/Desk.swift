import Contracts
import Testing
import ToolkitTestSupport
import TranslateCommon
@testable import TranslatePanel
import TranslateTestSupport

/// 直接造面板的状态，不经组件，因此碰不到窗口。引擎目录、路由与运行时是真的。
@MainActor final class Desk {
    let kit: TranslateBench, owner: Owner
    var bench: Bench { kit.bench }
    var local: FakeTranslationEngine { kit.local }
    var remote: FakeTranslationEngine { kit.remote }
    private var models: [PanelModel] = []
    private let stage = FakeStage()

    init(_ kit: TranslateBench = TranslateBench()) {
        self.kit = kit
        owner = Owner(component: "translate.panel", ledger: kit.bench.ledger)
    }
    @discardableResult func open(_ input: Content = .empty, following version: ContentVersion? = nil) -> PanelModel {
        let model = PanelModel(input, following: version, target: "zh-Hans", tools: .init(owner: owner, directory: kit.directory, preference: kit.preference, clipboard: kit.clipboard, handoff: kit.handoff,
                                                                    reveal: bench.fakes.reveal.service(for: owner)))
        model.stage = stage
        models.append(model)
        model.begin()
        return model
    }
    /// 打开并等到译好。
    func done(_ input: Content = .text("a"), following version: ContentVersion? = nil) async -> PanelModel {
        let model = open(input, following: version)
        #expect(await eventually { model.isDone })
        return model
    }
    /// 外接，已确认，正停在发送中。
    func sending(_ text: String = "a") async throws -> (PanelModel, FakeRun) {
        kit.prefer(TranslateBench.deepL)
        let model = open(.text(text))
        #expect(await eventually { model.phase == .waiting(.confirm) })
        model.press(.send)
        #expect(await eventually { model.phase == .running(.sending, partial: nil) })
        return (model, try #require(remote.last))
    }
    /// 让主线程上排着的任务都走一遍，用来确认「什么也没发生」。
    func settle() async { for _ in 0..<50 { await Task.yield() } }
}
extension PanelModel {
    var isDone: Bool { if case .done = phase { true } else { false } }
}
