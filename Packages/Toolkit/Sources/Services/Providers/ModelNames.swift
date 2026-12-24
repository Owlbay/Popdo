import ExternalRequests
import Foundation

struct ModelInfo: Codable, Hashable, Sendable {
    var id: String
    /// 厂商在列表里写明的；没写为 nil，不从名字猜。
    var acceptsImages: Bool?
}
/// 获取模型列表：只有鉴权，没有任何内容（SVC-03）。
struct ModelNames: ExternalAdapter {
    enum Style { case openAI, ollama }
    var style = Style.openAI
    func draft(_ input: Void, for service: ServiceConfiguration) throws(ExternalError) -> RequestDraft {
        RequestDraft(.get, path: style == .ollama ? "api/tags" : service.endpoint.modelPath("models"), timeout: .seconds(15))
    }
    func authentication(for draft: RequestDraft, service: ServiceConfiguration, secret: Secret?, at date: Date) throws(ExternalError) -> Authentication { .bearer(secret) }
    func reader() -> WholeResponse<[ModelInfo]> { WholeResponse(Self.parse) }

    /// 列表要存进偏好，个数和长度都要有个头。
    static func parse(_ data: Data) throws -> [ModelInfo] {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any], let items = (root["data"] ?? root["models"]) as? [[String: Any]] else { throw ExternalError.badResponse }
        var seen: Set<String> = []
        return items.compactMap { item -> ModelInfo? in
            guard let id = (item["id"] ?? item["model"] ?? item["name"]) as? String, !id.isEmpty, id.count <= 200, seen.insert(id).inserted else { return nil }
            return ModelInfo(id: id, acceptsImages: images(item))
        }.prefix(1000).map { $0 }
    }
    private static func images(_ item: [String: Any]) -> Bool? {
        if let inputs = (item["input_modalities"] ?? (item["architecture"] as? [String: Any])?["input_modalities"]) as? [String] { return inputs.contains("image") }
        if let list = item["capabilities"] as? [String] { return list.contains("vision") ? true : nil }
        return (item["capabilities"] as? [String: Any])?["vision"] as? Bool
    }
}
