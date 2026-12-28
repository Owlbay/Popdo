import CaptureEditor
import Contracts
import Testing
import ToolkitTestSupport

/// 只问路由，不建实例，不开窗口。
@MainActor @Suite struct 编辑的外部入口 {
    @Test func 系统服务交来图片与文件能打开_别的动作进不来() {
        let bench = RouterBench(EditorComponent.self), kinds = { (action: ActionID) in Set(Content.Kind.allCases.filter { bench.router.availability(of: action, kind: $0, from: .service) == nil }) }
        #expect(kinds("capture.editor.open") == [.image, .file])
        for action in EditorComponent.manifest.actions where action.id != "capture.editor.open" { #expect(kinds(action.id).isEmpty, "\(action.id)") }
        bench.host.disable("capture.editor")
        #expect(bench.router.availability(of: "capture.editor.open", kind: .file, from: .service) == .disabled("capture.editor"))
        #expect(bench.instance(EditorComponent.self) == nil)
    }
}
