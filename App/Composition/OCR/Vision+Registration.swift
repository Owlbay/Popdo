import OCRVision
import SwiftUI

extension Registration {
    static let ocrVision = Registration(plugin: "ocr", components: [OcrComponent.self],
                                        settings: [SettingsSection(component: "ocr.text", slot: .page(order: 0)) { AnyView(OcrSettings($0)) }])
}
