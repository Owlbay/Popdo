import Contracts
import OCRCommon
import OCRQuickCopy

extension Registration {
    /// 只是一项能力，没有自己的开关：OCR 组件领到它才有「框选取字并复制」。
    static let ocrQuickCopy = Registration(services: { app in
        app.capabilities.register(.ocrQuickCopy) { [unowned capabilities = app.capabilities] owner in
            QuickCopy(context: capabilities.context(for: owner, manifest: ComponentManifest(id: owner.component, title: "", enabledByDefault: true, actions: [], optional: QuickCopy.needs)))
        }
    })
}
