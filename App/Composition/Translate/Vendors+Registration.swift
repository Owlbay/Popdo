import Providers
import TranslateAPI
import TranslateCommon
import TranslateDeepL
import TranslateYoudao

extension Registration {
    /// 翻译接口的厂商，一家一行。
    private static let vendors: [(kind: ProviderKind, vendor: any TranslationVendor)] = [
        (.deepL, DeepLVendor()),
        (.youdao, YoudaoVendor()),
    ]
    static let translateVendors = Registration(services: { app in
        app.capabilities.register(.translationVendors) { _ in vendors.map(\.vendor) }
        for (kind, vendor) in vendors { app.providers.add(.translation(kind, by: vendor)) }
    })
}
