import AppKit
import Contracts
import Look
@testable import Selection
import Testing
import ToolkitTestSupport

/// 要屏幕。附属卡的规矩在 `SelectionAccessoryTests` 里测全了，这里只看真窗口：让开时真的不在屏上，恢复后键盘回来，点卡不会重新框选。
/// 与 `选区` 共用屏幕与键盘，所以挂在它下面，不会同时跑。
extension 选区 {
    @Test func 附属卡让开时窗口真的收起_恢复后键盘回来_点卡不重新框选() async throws {
        let desk = Desk([Desk.screen(width: 1200, height: 800)]), session = try await desk.begin(), stage = session.stage
        session.attach(NSStackView(views: [FloatingBarButton("复制") {}]))
        stage.drag(200, 200, to: 700, 300)
        let region = session.region
        let reader = Owner(component: "test.reader", ledger: desk.ledger), card = FloatingPlate(), service = desk.center.accessories(for: reader)
        NSLayoutConstraint.activate([card.widthAnchor.constraint(equalToConstant: 300), card.heightAnchor.constraint(equalToConstant: 100)])
        var pressed = 0
        let slot = try service.attach(card, for: Invocation(action: "reader.text", source: .selectionToolbar, version: session.version)) { pressed += 1 }
        stage.view.layoutSubtreeIfNeeded()
        let place = stage.view.convert(card.bounds, from: card)
        #expect(place == CGRect(x: 100, y: 150 + 14 + 44 + 10, width: 300, height: 100))
        stage.drag(place.midX * 2, place.midY * 2, to: place.midX * 2 + 200, place.midY * 2 + 60)
        #expect(session.region == region && session.accessory == "reader.text")

        let back = slot.stepAside()
        #expect(desk.panels.isEmpty && !stage.panel.isKeyWindow)
        back()
        stage.view.layoutSubtreeIfNeeded()
        #expect(desk.panels.count == 1 && stage.panel.isKeyWindow && stage.view.convert(card.bounds, from: card) == place)
        stage.press(.enter)
        #expect(pressed == 1)

        let again = slot.stepAside()
        reader.revoke()                                    // 确认框开着时接收方被停用
        #expect(desk.panels.count == 1 && stage.panel.isKeyWindow && session.accessory == nil && card.superview == nil)
        again()
        session.close()
        #expect(desk.isClean)
    }
}
