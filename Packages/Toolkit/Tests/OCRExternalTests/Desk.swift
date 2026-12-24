import CapabilityAccess
import Contracts
import CoreGraphics
import ExternalRequests
import Foundation
import ImageIO
import OCRCommon
@testable import OCRExternal
import Providers
import ToolkitTestSupport

/// 真的服务配置接真的发送边界，网络、确认框、偏好与钥匙串是替身。
@MainActor final class Desk {
    static let key = "sk-test-only"
    let bench = Bench([], types: []), transport = FakeTransport(), reviewer = FakeReviewer(), secrets = MemorySecrets()
    /// 图、范围与引擎合成的版本，平时由校对窗口拿着。
    let source = ContentSource()
    let providers: ProviderCenter
    private(set) lazy var engines = ExternalEngines(context: bench.capabilities.context(for: bench.ledger.host, manifest: ComponentManifest(id: "test", title: "", enabledByDefault: true, actions: [], optional: ExternalEngines.needs)))
    init() { providers = bench.addProviders(.chatVision, .paddleOCR, secrets: secrets, transport: transport, reviewer: reviewer) }

    static func chat(_ text: String, end: String = "stop") -> FakeTransport.Script {
        let content = String(decoding: try! JSONEncoder().encode(text), as: UTF8.self)
        return .init(text: #"{"choices":[{"message":{"content":\#(content)},"finish_reason":"\#(end)"}]}"#)
    }
    static let digits = #""rec_texts":["TAP 2468"],"rec_scores":[0.9],"rec_polys":[[[0,0],[9,0],[9,9]]]"#

    /// 添加一份，默认测试通过。
    @discardableResult func add(_ kind: ProviderKind = .model, name: String = "视觉模型", address: String = "https://vision.example.invalid/v1", isTested: Bool = true) async throws -> ServiceID {
        var draft = ProviderDraft(kind, for: .ocr)
        draft.values = [.name: name, .address: address]
        if kind.hasModels { draft.values[.model] = "demo-vision-7b" }
        draft.secret = Secret(Desk.key)
        if isTested {
            transport.script = kind.id == ProviderKind.paddleOCR.id ? .init(text: PaddleSample.answer(Desk.digits)) : Desk.chat("TAP 2468")
            draft.test = await providers.test(draft)
        }
        return try await providers.save(draft)
    }
    /// 加好一份，返回它的引擎；计数从这里起算。
    func engine(_ kind: ProviderKind = .model, address: String = "https://vision.example.invalid/v1") async throws -> any OcrEngine {
        let id = try await add(kind, address: address)
        tested = (transport.requests.count, reviewer.asked.count)
        return engines.engines.first { $0.info.id == ExternalEngines.id(id) }!
    }
    private var tested = (requests: 0, asked: 0)
    /// 测试服务那几次不算。
    var sent: [URLRequest] { Array(transport.requests.dropFirst(tested.requests)) }
    var asked: [RequestSummary] { Array(reviewer.asked.dropFirst(tested.asked)) }

    func image(_ picture: CGImage = TestImage.make(), scale: CGFloat = 1) throws -> ImageRef { try ImageRef(copying: picture, scale: scale, owner: bench.ledger.host) }
    func recognize(_ engine: any OcrEngine, _ image: ImageRef, region: CGRect? = nil) async -> Result<Recognition, OcrFailure> {
        do throws(OcrFailure) { return .success(try await engine.recognize(image, region: region, following: source.current) { _, _ in }) } catch { return .failure(error) }
    }
}
extension Result {
    var error: Failure? { if case .failure(let error) = self { error } else { nil } }
}
extension URLRequest {
    /// 正文里那张图。
    var picture: Data? {
        guard let body = httpBody, let root = try? JSONSerialization.jsonObject(with: body) as? [String: Any] else { return nil }
        if let file = root["file"] as? String { return Data(base64Encoded: file) }
        let parts = (root["messages"] as? [[String: Any]])?.first?["content"] as? [[String: Any]]
        let url = (parts?.last?["image_url"] as? [String: Any])?["url"] as? String
        return url.flatMap { $0.hasPrefix("data:image/png;base64,") ? Data(base64Encoded: String($0.dropFirst(22))) : nil }
    }
}
extension RequestSummary {
    var picture: Data? { if case .image(let data) = content { data } else { nil } }
}
func decode(_ png: Data) -> CGImage? { CGImageSourceCreateWithData(png as CFData, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) } }
