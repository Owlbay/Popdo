import AppKit
import Contracts
import Testing
import ToolkitTestSupport
import TranslateCommon
@testable import TranslatePanel
import TranslateTestSupport

/// 只记录、不显示的一扇窗。
@MainActor final class FakeSurface: PanelSurface {
    let model: PanelModel, size: CGSize, events: PanelEvents
    private(set) var fronted = 0, isClosed = false
    init(_ model: PanelModel, _ size: CGSize, _ events: PanelEvents) { self.model = model; self.size = size; self.events = events }
    var window: NSWindow? { nil }
    func mount(_ view: NSView) -> @MainActor () -> Void { {} }
    func stepAside() -> @MainActor () -> Void { {} }
    func bringForward() { fronted += 1; events.onFront() }
    func close() { if !isClosed { isClosed = true; events.onClose() } }
}

/// 从路由发起、组件是真的，只有窗口是替身：在组件开第一扇窗之前就换掉它开窗的那一步。
/// 因此不会有窗口出现，随时能跑。
@MainActor final class Desk {
    let kit: TranslateBench, panel: TranslatePanelComponent
    /// 前台应用里选中的文字，默认没有选中。
    let selected = FakeSelectedText()
    private(set) var surfaces: [FakeSurface] = []
    var bench: Bench { kit.bench }
    var local: FakeTranslationEngine { kit.local }
    var remote: FakeTranslationEngine { kit.remote }

    init(_ kit: TranslateBench = TranslateBench([TranslatePanelComponent.self])) throws {
        self.kit = kit
        kit.bench.capabilities.register(.selectedText) { [selected] _ in selected }
        PanelPreferences.update(kit.bench.fakes.vault.preferences("translate.panel", version: 1)) { $0.target = "zh-Hans" }   // 不随这台电脑的语言变
        panel = try #require(kit.bench.runtime.activate("translate.panel").0 as? TranslatePanelComponent)
        panel.present = { [unowned self] model, size, _, events in
            let surface = FakeSurface(model, size, events)
            surfaces.append(surface)
            return surface
        }
    }
    @discardableResult func open(_ input: Content = .empty, from entry: EntryID = .menu, version: ContentVersion? = nil) async throws -> PanelModel {
        try await bench.run("translate.text", from: entry, input: input, version: version)
        return try #require(surfaces.last?.model)
    }
    var store: any Preferences { bench.fakes.vault.preferences("translate.panel", version: 1) }
    /// 打开并等到译好。
    func done(_ input: Content = .text("a")) async throws -> PanelModel {
        let model = try await open(input)
        #expect(await eventually { model.isDone })
        return model
    }
    /// 外接，已确认，正停在发送中。
    func sending(_ text: String = "a") async throws -> (PanelModel, FakeRun) {
        kit.prefer(TranslateBench.deepL)
        let model = try await open(.text(text))
        #expect(await eventually { model.phase == .waiting(.confirm) })
        model.press(.send)
        #expect(await eventually { model.phase == .running(.sending, partial: nil) })
        return (model, try #require(remote.last))
    }
    /// 放开手里的窗，好看它是不是真的没人留着。
    func forget() { surfaces = [] }
    /// 让主线程上排着的任务都走一遍，用来确认「什么也没发生」。
    func settle() async { for _ in 0..<50 { await Task.yield() } }
}
extension PanelModel {
    var isDone: Bool { if case .done = phase { true } else { false } }
}
