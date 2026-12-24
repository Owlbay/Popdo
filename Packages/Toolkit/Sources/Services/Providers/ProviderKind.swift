import AppKit
import Contracts
import ExternalRequests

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
    /// 选类型时的图标，与「已添加」里的图标。
    public var symbol: String, entrySymbol: String
    public var order: Int
    /// 用户不必填的固定地址。
    public var address: String?
    public var fields: [ProviderField]
    /// 单张图片最多多少字节，照服务商的说明填；没有把握就留空，不猜。组件从 `ServiceConfiguration.imageLimit` 读到。
    public var imageLimit: Int?
    /// 已交付的用途，由目录填。多于一种时表单末尾单选。
    public internal(set) var uses: [ServicePurpose] = []
    /// 能不能取模型列表。
    public var hasModels: Bool { fields.contains { $0.id == .model } }
    public init(id: ServiceKind, title: String, symbol: String, entrySymbol: String, order: Int, address: String? = nil, fields: [ProviderField]) {
        self.id = id; self.title = title; self.symbol = symbol; self.entrySymbol = entrySymbol; self.order = order
        self.address = address; self.fields = fields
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
        ProviderField(.address, "套餐", options: [.init("Free", "https://api-free.deepl.com"), .init("Pro", "https://api.deepl.com")]),
        ProviderField(.secret, "密钥"),
    ])
    public static let youdao = ProviderKind(id: "youdao", title: "有道", symbol: "server.rack", entrySymbol: "server.rack", order: 20, address: "https://openapi.youdao.com", fields: [
        ProviderField(.account, "应用 ID"), ProviderField(.secret, "应用密钥"),
    ])
    /// Chat Completions 与 `/v1/audio/transcriptions` 这一类。
    public static let model = ProviderKind(id: "model", title: "模型接口", symbol: "cube", entrySymbol: "cube", order: 30, fields: [
        ProviderField(.name, "名称"), ProviderField(.address, "地址"), ProviderField(.secret, "密钥", isRequired: false), ProviderField(.model, "模型"),
    ])
    public static let paddleOCR = ProviderKind(id: "paddleocr", title: "PaddleOCR", symbol: "text.viewfinder", entrySymbol: "cube", order: 40, fields: [
        ProviderField(.address, "地址"), ProviderField(.secret, "密钥", isRequired: false),
    ])
    public static let whisper = ProviderKind(id: "whisper.cpp", title: "whisper.cpp", symbol: "mic", entrySymbol: "cube", order: 50, fields: [
        ProviderField(.address, "地址"),
    ])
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
