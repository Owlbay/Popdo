import Providers
import TranslateAPI
import TranslateAzure
import TranslateCommon
import TranslateDeepL
import TranslateGoogle
import TranslateLibre
import TranslateNiu
import TranslateYoudao

extension Registration {
    /// 翻译接口的厂商，一家一行。
    private static let vendors: [(kind: ProviderKind, vendor: any TranslationVendor)] = [
        (.deepL, DeepLVendor()),
        (.youdao, YoudaoVendor()),
        (.google, GoogleVendor()),
        (.azure, AzureVendor()),
        (.niutrans, NiuVendor()),
        (.libreTranslate, LibreVendor()),
    ]
    static let translateVendors = Registration(services: { app in
        app.capabilities.register(.translationVendors) { _ in vendors.map(\.vendor) }
        for (kind, vendor) in vendors { app.providers.add(.translation(kind, by: vendor)) }
    })
}
