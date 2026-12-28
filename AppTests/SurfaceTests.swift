import CaptureEditor
import CapturePin
import CommandRouting
import Contracts
@testable import Popdo
import Testing

@MainActor @Suite struct 截图动作的入口 {
    /// 别的组件的结果面板按内容取到编辑与钉住；系统服务菜单交来的文字只有钉住接得住，图片两个都接得住，文件交给编辑。
    @Test func 结果面板与系统服务_按内容取到编辑与钉住() {
        let router = CommandRouter.stub(EditorComponent.self, PinComponent.self)
        #expect(router.actions(for: .image, from: .resultPanel).map(\.id) == ["capture.editor.open", "capture.pin.pin"])
        #expect(router.actions(for: .text, from: .resultPanel).map(\.id) == ["capture.pin.pin"])
        #expect(router.actions(for: .text, from: .service).map(\.id) == ["capture.pin.pin"])
        #expect(router.actions(for: .image, from: .service).map(\.id) == ["capture.editor.open", "capture.pin.pin"])
        #expect(router.actions(for: .file, from: .service).map(\.id) == ["capture.editor.open"])
    }
    /// 外部入口写死（CTL-08）：多一个就要先改规格。照正式的目录核对，单独构建的只核对装上的。
    @Test func 能从系统服务进来的只有这五个() {
        let catalog = Catalog(host: HostComponent.manifest, plugins: Composition.plugins), found = catalog.actions.filter { $0.entries.contains(.service) }
        let expected: [ActionID] = ["capture.editor.open", "capture.pin.pin", "ocr.text.recognize", "record.gif.convert", "translate.text"]
        #expect(Set(found.map(\.id)) == Set(expected.filter { catalog.action($0) != nil }))
        #expect(found.allSatisfy { $0.effects.isDisjoint(with: [.readsClipboard, .capturesScreen, .recordsAudio, .controlsOtherApp, .startsLiveCapture, .sendsNetwork, .writesFile]) })
    }
}
