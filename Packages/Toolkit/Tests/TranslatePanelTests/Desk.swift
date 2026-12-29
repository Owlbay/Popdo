import Contracts
import Foundation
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
    /// 停顿照它走，不等真实时间。
    let clock = ManualClock()
    /// 「停止输入后自动翻译」。
    var isAutomatic = true

    init(_ kit: TranslateBench = TranslateBench()) {
        self.kit = kit
        owner = Owner(component: "translate.panel", ledger: kit.bench.ledger)
    }
    @discardableResult func open(_ input: Content = .empty, following version: ContentVersion? = nil, isFromOutside: Bool = false) -> PanelModel {
        let model = PanelModel(input, following: version, isFromOutside: isFromOutside, target: "zh-Hans", tools: .init(owner: owner, directory: kit.directory, preference: kit.preference, clipboard: kit.clipboard, handoff: kit.handoff,
                                                                    reveal: bench.fakes.reveal.service(for: owner),
                                                                    isAutomatic: { [unowned self] in isAutomatic }, wait: { [clock] in await clock.wait($0) }))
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
    /// 首选换成记住了确认的 DeepL。
    func preferRemembered() {
        var route = TranslateBench.deepL
        route.skipsConfirm = true
        remote.routes = [route, TranslateBench.youdao]
        kit.prefer(route)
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
/// 要写出处的两家：一家非写不可，一家可以不带走。本机引擎换上它就当场译好。
enum Credits {
    static let google = VendorCredit(text: "由 Google 翻译提供支持", image: "没有这张图", link: URL(string: "https://google.example.invalid"), mustStay: true)
    static let niu = VendorCredit(text: "由小牛翻译提供技术支持", link: URL(string: "https://niu.example.invalid"))
    static func route(_ credit: VendorCredit, _ title: String = "小牛翻译") -> RouteInfo { RouteInfo(id: .system, title: title, symbol: "server.rack", isExternal: false, credit: credit) }
}
extension PanelModel {
    var isDone: Bool { if case .done = phase { true } else { false } }
}
