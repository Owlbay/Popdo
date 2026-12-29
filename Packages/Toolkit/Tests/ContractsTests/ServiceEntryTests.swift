import Foundation
import Testing

/// 系统服务菜单是外部入口（CTL-08）：能从这里进来的动作写死在下面，多一个少一个都要先改规格。
/// 组件都在别的目标里，这里只能对源码；应用测试「截图动作的入口」用正式的目录再核对一遍。
@Suite struct 服务菜单的动作全集 {
    /// 清单里 `entries` 写了 `.service` 的动作，原样取它的 `id`。
    static func ids(in text: String) -> [String] {
        text.matches(of: /entries:\s*\[([^\]]*)\]/).filter { $0.output.1.contains(/\.service\b/) }.map { entry in
            text[..<entry.range.lowerBound].matches(of: /\bid:\s*([^,\s]+),/).last.map { String($0.output.1) } ?? "没有编号"
        }
    }

    @Test func 只有这五个() {
        let files = 依赖方向.swiftFiles(in: 依赖方向.sources.appending(path: "Plugins")) + 依赖方向.swiftFiles(in: 依赖方向.app)
        #expect(files.count > 100)                       // 目录写错时不至于空跑
        let found = files.flatMap { file in Self.ids(in: file.text).map { "\(file.name) \($0)" } }
        #expect(found.sorted() == [
            #"EditorComponent.swift "capture.editor.open""#,
            "GIFComponent.swift convert",
            "OcrComponent.swift OcrID.recognize",
            #"PanelComponent.swift "translate.text""#,
            #"PinComponent.swift "capture.pin.pin""#,
        ])
    }
    @Test func 几种写法都查得出() {
        #expect(Self.ids(in: #"ActionDescriptor(id: "a.go", title: "执行", entries: [.menu, .service])"#) == [#""a.go""#])
        #expect(Self.ids(in: ".init(id: go, title: t,\n  requires: [Capability.files.id],\n  entries: [\n    .service,\n    .intake])") == ["go"])
        #expect(Self.ids(in: #"ActionDescriptor(id: "a.go", entries: [.menu]), ActionDescriptor(id: "a.no", entries: [EntryID.service])"#) == [#""a.no""#])
        #expect(Self.ids(in: #"ActionDescriptor(id: "a.go", title: "执行", entries: [.menu, .services])"#).isEmpty)
    }
}
