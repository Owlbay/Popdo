import Contracts
import Foundation
import OCRCommon
import OCRFormula

extension Registration {
    /// 只是一项能力，没有自己的开关：OCR 组件领到它才有「框选公式转 LaTeX」。模型放在 OCR 的缓存目录里，用户同意后才下载。
    static let ocrFormula = Registration(services: { app in
        app.capabilities.register(.ocrFormula) { [unowned capabilities = app.capabilities, downloads = app.downloads] owner in
            let context = capabilities.context(for: owner, manifest: ComponentManifest(id: owner.component, title: "", enabledByDefault: true, actions: [], optional: [Capability.workload.id, Capability.dataFolder.id]))
            // 取不到目录就给一个写不进去的：当作没有模型，下载时照实报错。
            let cache = (try? context.service(.dataFolder).url(.cache)) ?? URL(filePath: "/dev/null")
            return FormulaModelStore(cache: cache, transport: downloads, workload: try? context.service(.workload))
        }
    })
}
