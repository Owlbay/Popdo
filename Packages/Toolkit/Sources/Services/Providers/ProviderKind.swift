import AppKit
import Contracts
import ExternalRequests
import Words

public struct ProviderField: Identifiable, Equatable, Sendable {
    /// 与 `ServiceConfiguration` 的项一一对应。
    public enum ID: String, Sendable, CaseIterable { case name, address, region, account, secret, model }
    public struct Option: Equatable, Sendable {
        public var title: String, value: String
        public init(_ title: String, _ value: String) { self.title = title; self.value = value }
    }
    public var id: ID
    public var title: String
    public var isRequired: Bool
    /// 非空就是单选。
    public var options: [Option]
    public init(_ id: ID, _ title: String, isRequired: Bool = true, options: [Option] = []) {
        self.id = id; self.title = title; self.isRequired = isRequired; self.options = options
    }
}

/// 一种服务的表单。页面照 `fields` 摆，不为某个厂商另写界面。
public struct ProviderKind: Identifiable, Equatable, Sendable {
    public var id: ServiceKind
    public var title: String
    /// 别的语言里的 `title`，只用来认出没改过的默认名。
    public var otherTitles: [String] = []
    /// 选类型时的图标，与「已添加」里的图标。
    public var symbol: String, entrySymbol: String
    public var order: Int
    /// 用户不必填的固定地址。
    public var address: String?
    public var fields: [ProviderField]
    /// 填之前要知道的：要不要绑卡、用完怎样。
    public var note: String?
    /// 去哪里申请或安装。
    public var signUp: URL?
    /// 已有账号时去哪里看密钥；没有固定网址的留空。
    public var keys: URL?
    /// 条款要求能看到的声明全文，逐字照抄，不翻译。
    public var legal: String?
    /// 单张图片最多多少字节，照服务商的说明填；没有把握就留空，不猜。组件从 `ServiceConfiguration.imageLimit` 读到。
    public var imageLimit: Int?
    /// 已交付的用途，由目录填。多于一种时表单末尾单选。
    public internal(set) var uses: [ServicePurpose] = []
    /// 能不能取模型列表。
    public var hasModels: Bool { fields.contains { $0.id == .model } }
    public init(id: ServiceKind, title: String, symbol: String, entrySymbol: String, order: Int, address: String? = nil, fields: [ProviderField],
                note: String? = nil, signUp: URL? = nil, keys: URL? = nil, legal: String? = nil) {
        self.id = id; self.title = title; self.symbol = symbol; self.entrySymbol = entrySymbol; self.order = order
        self.address = address; self.fields = fields; self.note = note; self.signUp = signUp; self.keys = keys; self.legal = legal
    }
    /// 名字各种语言不同的类型。
    private init(id: ServiceKind, title: Name, symbol: String, entrySymbol: String, order: Int, address: String? = nil, fields: [ProviderField],
                 note: String? = nil, signUp: URL? = nil, keys: URL? = nil, legal: String? = nil) {
        self.init(id: id, title: title.text, symbol: symbol, entrySymbol: entrySymbol, order: order, address: address, fields: fields, note: note, signUp: signUp, keys: keys, legal: legal)
        otherTitles = title.others
    }
    /// 服务的名称该怎么显示。等于任一语言默认名（可带编号）的就是没改过，照现在的类型名写；改过的原样返回。
    /// 名称必填的类型没有默认名，都是用户写的。
    func shownName(_ saved: String) -> String {
        guard !fields.contains(where: { $0.id == .name && $0.isRequired }) else { return saved }
        for title in otherTitles where saved.hasPrefix(title) {
            let number = saved.dropFirst(title.count)
            if number.isEmpty || number.wholeMatch(of: /\ ([2-9]|[1-9][0-9]+)/) != nil { return self.title + number }
        }
        return saved
    }
    /// 出错时红框落在哪一格；与具体字段无关的为 nil。
    public func field(for error: ExternalError) -> ProviderField.ID? {
        let id: ProviderField.ID? = switch error {
        case .unauthorized: .secret
        case .badAddress, .insecureAddress, .unreachable, .redirected: .address
        default: nil
        }
        return id.flatMap { id in fields.contains { $0.id == id } ? id : nil }
    }

    public static let deepL = ProviderKind(id: "deepl", title: "DeepL", symbol: "server.rack", entrySymbol: "server.rack", order: 10, fields: [
        ProviderField(.address, tr("套餐"), options: [.init("Free", "https://api-free.deepl.com"), .init("Pro", "https://api.deepl.com")]),
        ProviderField(.secret, tr("密钥")),
    ], note: tr("免费档会保存原文和译文，别翻译隐私内容。提示密钥无效时，换另一个套餐再测"), signUp: URL(string: "https://www.deepl.com/pro#api"),
       keys: URL(string: "https://www.deepl.com/your-account/keys"))
    public static let youdao = ProviderKind(id: "youdao", title: name("有道"), symbol: "server.rack", entrySymbol: "server.rack", order: 20, address: "https://openapi.youdao.com", fields: [
        ProviderField(.account, tr("应用 ID")), ProviderField(.secret, tr("应用密钥")),
    ], signUp: URL(string: "https://ai.youdao.com/console/#/app-overview/create-application"), keys: URL(string: "https://ai.youdao.com/console/"))
    public static let google = ProviderKind(id: "google", title: name("谷歌翻译"), symbol: "server.rack", entrySymbol: "server.rack", order: 21, address: "https://translation.googleapis.com", fields: [
        ProviderField(.secret, tr("密钥")),
    ], note: tr("要绑卡。每月前 50 万字符免费，超出会扣费。可在谷歌云把每日上限调到约 1.6 万，但不保证完全不扣费"), signUp: URL(string: "https://console.cloud.google.com/apis/enableflow?apiid=translate.googleapis.com"),
       keys: URL(string: "https://console.cloud.google.com/apis/credentials"),
       // https://docs.cloud.google.com/translate/attribution
       legal: "THIS SERVICE MAY CONTAIN TRANSLATIONS POWERED BY GOOGLE. GOOGLE DISCLAIMS ALL WARRANTIES RELATED TO THE TRANSLATIONS, EXPRESS OR IMPLIED, INCLUDING ANY WARRANTIES OF ACCURACY, RELIABILITY, AND ANY IMPLIED WARRANTIES OF MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT.")
    public static let azure = ProviderKind(id: "azure", title: name("微软翻译"), symbol: "server.rack", entrySymbol: "server.rack", order: 22, address: "https://api.cognitive.microsofttranslator.com", fields: [
        ProviderField(.secret, tr("密钥")), ProviderField(.region, tr(key: .init("service.region", defaultValue: "区域", comment: "云服务所在的地区，如 eastasia")), isRequired: false),
    ], note: tr("要绑卡。选 F0 档每月 200 万字符免费，用完即停；试用 30 天后要转成即付即用"), signUp: URL(string: "https://portal.azure.com/#create/Microsoft.CognitiveServicesTextTranslation"))
    public static let niutrans = ProviderKind(id: "niutrans", title: name("小牛翻译"), symbol: "server.rack", entrySymbol: "server.rack", order: 23, address: "https://api.niutrans.com", fields: [
        ProviderField(.account, tr("应用 ID")), ProviderField(.secret, tr("密钥")),
    ], note: tr("每天 20 万字符免费。原文会在它的服务器上保留约 3 个月"), signUp: URL(string: "https://niutrans.com"), keys: URL(string: "https://niutrans.com/cloud/api/list"))
    /// 用户自己装的，地址由用户填，通常没有密钥。
    public static let libreTranslate = ProviderKind(id: "libretranslate", title: "LibreTranslate", symbol: "server.rack", entrySymbol: "server.rack", order: 24, fields: [
        ProviderField(.address, tr("地址")), ProviderField(.secret, tr("密钥"), isRequired: false),
    ], note: tr("填自己装好的地址，如 http://localhost:5001。Mac 的 5000 端口常被隔空播放占用，启动时换一个"), signUp: URL(string: "https://docs.libretranslate.com/guides/installation/"))
    /// Chat Completions 与 `/v1/audio/transcriptions` 这一类。
    public static let model = ProviderKind(id: "model", title: name("模型接口"), symbol: "cube", entrySymbol: "cube", order: 30, fields: [
        ProviderField(.name, tr("名称")), ProviderField(.address, tr("地址")), ProviderField(.secret, tr("密钥"), isRequired: false), ProviderField(.model, tr("模型")),
    ])
    public static let paddleOCR = ProviderKind(id: "paddleocr", title: "PaddleOCR", symbol: "text.viewfinder", entrySymbol: "cube", order: 40, fields: [
        ProviderField(.address, tr("地址")), ProviderField(.secret, tr("密钥"), isRequired: false),
    ])
    public static let whisper = ProviderKind(id: "whisper.cpp", title: "whisper.cpp", symbol: "mic", entrySymbol: "cube", order: 50, fields: [
        ProviderField(.address, tr("地址")),
    ])
}

extension ServiceKind {
    /// 密钥那一格叫 App Secret（有道）：说它不对时照这个叫，不叫 API key。中文都叫密钥。
    public var hasAppSecret: Bool { self == ProviderKind.youdao.id }
}

extension ProviderKind {
    /// 在设置里查这家服务时认的叫法。微软那家英文叫 Azure Translator，照旧名也要找得到。
    public var searchNames: [String] { [title] + otherTitles + (id == Self.azure.id ? ["Microsoft Translator"] : []) }
}

/// 一次测试看出了什么。
public struct ProviderVerdict: Codable, Equatable, Sendable {
    public var state: CapabilityState, streams: Bool
    public init(_ state: CapabilityState = .verified, streams: Bool = false) { self.state = state; self.streams = streams }
}

/// 一个已交付的适配器：哪种服务的哪种用途、怎么测试。由提供它的组件在自己的登记文件里交给 `ProviderCenter.add`，
/// 没有登记的类型和用途不会出现在界面上。
public struct ProviderSupport: Sendable {
    public let kind: ProviderKind, purpose: ServicePurpose
    let test: @MainActor @Sendable (ExternalClient, ServiceID, NSWindow?) async throws(ExternalError) -> ProviderVerdict
    /// - Parameter sample: 合成样本，不得含用户内容。与业务走同一个适配器，才证明得了业务能用。
    /// - Parameter judge: 看结果够不够格。`failure` 归类成 `.unsuitable(原因)` 的，直接记成不兼容。
    public init<A: ExternalAdapter>(_ kind: ProviderKind, for purpose: ServicePurpose, adapter: A, sample: @escaping @Sendable () -> A.Input,
                                    judge: @escaping @Sendable (A.Reader.Output) throws(ExternalError) -> ProviderVerdict = { _ in ProviderVerdict() }) {
        self.kind = kind; self.purpose = purpose
        test = { client, service, window async throws(ExternalError) in
            let call = ExternalCall(adapter, input: sample(), service: service, kind: .test)
            guard case .approved(let approval) = try await client.confirm(call, on: window) else { throw .cancelled }
            do throws(ExternalError) { return try judge(try await client.send(call, approval: approval)) } catch {
                if case .unsuitable(let reason) = error { return ProviderVerdict(.incompatible(reason)) }
                throw error
            }
        }
    }
}
