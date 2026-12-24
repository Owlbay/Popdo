import AppKit
import Contracts
import Foundation
@testable import MacToolkit
import Testing

/// 登记表与检查清单对得上（T07）。清单里没有的组件不会被测到，没有人提供的依赖要到用户点了才发现。
@MainActor @Suite(.serialized) final class 交付清单 {
    /// 组件、插件、默认开关、拥有清单的目标，与 `Verification/StageReports/combos.json` 相同，由包测试 ReleaseMatrix 核对。
    /// 抄一份而不读那个文件：测试跑在应用进程里，读仓库里的文件会让系统弹出「访问桌面文件夹」的授权。
    private static let listed = [
        "search.apps search on SearchApps",
        "search.files search on SearchFiles",
        "capture.shot capture on CaptureShot",
        "capture.editor capture on CaptureEditor",
        "capture.pin capture on CapturePin",
        "capture.scroll capture off CaptureScroll",
        "clipboard.history clipboard off ClipboardHistory",
        "ocr.text ocr on OCRVision",
        "translate.system translate on TranslateSystem",
        "translate.model translate off TranslateModel",
        "translate.api translate off TranslateAPI",
        "speech.dictation speech off SpeechDictation",
        "record.video record off RecordVideo",
        "record.gif record off RecordGIF",
        "windows.layout windows off WindowsLayout",
        "shortcuts.map shortcuts on ShortcutsMap",
    ]
    /// 没有开关、随插件在的公共部分。
    private static let shared: Set<ComponentID> = ["translate.panel", "record.controls"]
    private let folder = temporaryFolder()
    deinit { try? FileManager.default.removeItem(at: folder) }
    private func make() throws -> Composition {
        Composition(shell: RecordingShell(), defaults: try #require(UserDefaults(suiteName: folder.appending(path: UUID().uuidString).path)), dataFolder: folder,
                    permissions: NoPermissions(), focus: FakeDesk().focus)
    }

    @Test func 每个组件的编号_归属_默认开关与目标都和清单一致() {
        for registration in Composition.registrations {
            for type in registration.components where !Self.shared.contains(type.manifest.id) {
                let manifest = type.manifest, module = String(reflecting: type).split(separator: ".")[0]
                let entry = "\(manifest.id) \(registration.plugin?.rawValue ?? "") \(manifest.enabledByDefault ? "on" : "off") \(module)"
                #expect(Self.listed.contains(entry), "\(entry) 与清单不符")
            }
        }
    }
    @Test func 没有冲突_每个动作要的能力都有人提供() throws {
        let app = try make(), catalog = app.center.catalog, provided = catalog.components.reduce(into: Set()) { $0.formUnion($1.provides) }
        // 只有公共部分的功能不列出，别的一个都不能少。
        let missing = Composition.registrations.flatMap(\.components).map { $0.manifest.id }.filter { catalog.component($0) == nil }
        #expect(catalog.conflicts.isEmpty && missing.allSatisfy(Self.shared.contains), "\(missing)")
        for action in catalog.actions { for need in action.requires { #expect(provided.contains(need) || app.capabilities.contains(need), "\(action.id) 需要 \(need)") } }
    }
    /// LIT-05：只开一项时其余没有执行实例；开着不等于在运行，没用过的那一项自己也没有。
    @Test func 逐项只开一个_全都没有实例_账上为零() async throws {
        let app = try make(), all = app.center.catalog.components.map(\.id).filter { !Self.shared.contains($0) }
        for id in all {
            try await app.runtime.disable(Set(all))
            try app.runtime.enable([id])
            #expect(app.runtime.switches.enabled == [id])
            #expect(all.allSatisfy { app.runtime.liveInstance(of: $0) == nil } && app.ledger.entries().isEmpty, "\(id)")
        }
    }
}
