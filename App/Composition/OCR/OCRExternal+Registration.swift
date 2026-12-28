import Contracts
import OCRCommon
import OCRExternal
import Providers

extension Registration {
    /// 外接 OCR：模型接口与 PaddleOCR。没有自己的开关，OCR 组件领到它，识别服务里才有「系统」以外的。
    static let ocrExternal = Registration(services: { app in
        app.providers.add(.chatVision)
        app.providers.add(.paddleOCR)
        app.capabilities.register(.ocrEngines) { [unowned capabilities = app.capabilities] owner in
            ExternalEngines(context: capabilities.context(for: owner, manifest: ComponentManifest(id: owner.component, title: "", enabledByDefault: true, actions: [], optional: ExternalEngines.needs)))
        }
    })
}
