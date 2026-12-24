import Contracts

/// 用什么把声音变成文字。
public enum RecognitionChoice: Sendable, Hashable { case system, service(String) }

public struct TranscriptionService: Sendable, Identifiable, Equatable {
    public let id: String, title: String
    /// 主机，如「127.0.0.1:8080」。
    public let detail: String
    /// 现在不能用的原因，如「要先测试」；能用为 nil。
    public let problem: String?
    public init(id: String, title: String, detail: String, problem: String? = nil) { self.id = id; self.title = title; self.detail = detail; self.problem = problem }
}

public enum TranscriptionOutcome: Sendable, Equatable {
    case text(String)
    /// 确认框里点了「重录」。
    case rerecord
    /// 标题、补充一句、能不能「重新发送…」。片段由调用方留着。
    case failed(title: String, detail: String?, canResend: Bool)
    /// 所选服务不在了或还没有服务。
    case noService
}

/// 能力 `.clipTranscription`：把一段录音交给外接服务（T33）。可缺席，缺了只用系统识别。
@MainActor public protocol ClipTranscription: AnyObject {
    /// 服务清单或选择变了。
    var changes: ChangeSignal { get }
    /// 只读配置，不探测网络。
    var services: [TranscriptionService] { get }
    /// 就是「服务」页里转写的首选，两处是同一份。
    var choice: RecognitionChoice { get set }
    /// 预览确认 → 只发一次 → 文字。用户取消预览、Task 被取消都抛 `.cancelled`；取消时收起确认框再返回。
    /// - Parameter language: BCP-47，如 `zh-CN`。
    /// - Parameter onSend: 用户确认之后、发出之前通知一次，听写据此才显示「正在转写」。
    func transcribe(_ clip: AudioClip, language: String, onSend: @escaping @MainActor () -> Void) async throws(ActionError) -> TranscriptionOutcome
}
extension Capability where Service == any ClipTranscription { public static var clipTranscription: Self { Self("speech.transcription") } }
