import Contracts
import OCRCommon
import OCRFormula

extension Registration {
    /// 只是一项能力，没有自己的开关：OCR 组件领到它才有「框选公式转 LaTeX」。模型等到真要认时才读进来。
    static let ocrFormula = Registration(services: { app in
        app.capabilities.register(.ocrFormula) { [unowned capabilities = app.capabilities] owner in
            let context = capabilities.context(for: owner, manifest: ComponentManifest(id: owner.component, title: "", enabledByDefault: true, actions: [], optional: [Capability.workload.id]))
            return FormulaEngine(workload: try? context.service(.workload))
        }
    })
}
