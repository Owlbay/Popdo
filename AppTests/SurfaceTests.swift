import CaptureEditor
import CapturePin
import CommandRouting
import Contracts
@testable import MacToolkit
import Testing

@MainActor @Suite struct 截图动作的入口 {
    /// 别的组件的结果面板按内容取到编辑与钉住；系统服务菜单的「钉住所选文字」只有钉住接得住。
    @Test func 结果面板取得到编辑与钉住_系统服务只有钉住() {
        let router = CommandRouter.stub(EditorComponent.self, PinComponent.self)
        #expect(router.actions(for: .image, from: .resultPanel).map(\.id) == ["capture.editor.open", "capture.pin.pin"])
        #expect(router.actions(for: .text, from: .resultPanel).map(\.id) == ["capture.pin.pin"])
        #expect(router.actions(for: .text, from: .service).map(\.id) == ["capture.pin.pin"])
        #expect(router.availability(of: "capture.pin.pin", kind: .image, from: .service) == .notAccepted)
    }
}
