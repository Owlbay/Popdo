import Contracts
import ExternalRequests
import Foundation
import Providers
import SpeechCommon

/// 把听写的录音交给 whisper.cpp 或云端转写。不留录音：片段由听写拿着，这里用完即放。
@MainActor public final class ExternalTranscription: ClipTranscription {
    /// 领 `.external` 用的清单。
    public nonisolated static let manifest = ComponentManifest(id: "speech.transcription", title: "外接转写", enabledByDefault: true, actions: [], optional: [Capability.external.id])
    private let owner: Owner, providers: any ProviderDirectory, context: ComponentContext
    public init(context: ComponentContext, providers: any ProviderDirectory) { owner = context.owner; self.context = context; self.providers = providers }

    public var changes: ChangeSignal { providers.changes }
    /// 还不能选的也列出来，第二行写明原因，免得像是没添加上。
    public var services: [TranscriptionService] {
        providers.choices(for: .transcribe).compactMap { choice in
            guard let service = service(choice) else { return nil }
            return TranscriptionService(id: service.id.rawValue, title: service.name, detail: [service.endpoint.host, reason(choice)].compactMap(\.self).joined(separator: "，"))
        }
    }
    /// 选不了的（没测过、密钥无效）写进去不生效，原因已经在 `services` 里。
    public var choice: RecognitionChoice {
        get { providers.preferred(for: .transcribe).map { .service($0.rawValue) } ?? .system }
        set {
            guard owner.isActive else { return }
            let id: ServiceID? = if case .service(let id) = newValue { ServiceID(id) } else { nil }
            try? providers.setPreferred(id, for: .transcribe)
        }
    }
    /// 已删除、改了用途的返回 nil。
    private func service(_ choice: ProviderChoice) -> ServiceConfiguration? {
        choice.id.flatMap(providers.configuration).flatMap { $0.purpose == .transcribe ? $0 : nil }
    }
    private func reason(_ choice: ProviderChoice) -> String? {
        switch choice.state { case .ready: nil; case .needsTest: "要先测试"; case .blocked(let reason): reason }
    }

    public func transcribe(_ clip: AudioClip, language: String, onSend: @escaping @MainActor () -> Void) async throws(ActionError) -> TranscriptionOutcome {
        try owner.checkActive()
        guard let id = providers.preferred(for: .transcribe), let choice = providers.choices(for: .transcribe).first(where: { $0.id == id }),
              let service = service(choice), let external = try? context.service(.external) else { return .noService }
        // 改过地址、换过密钥的要重新测试才能用（SVC-04）。录音留着，测过再发。
        if let reason = reason(choice) { return .failed(title: service.name, detail: reason, canResend: true) }
        let speech = TranscriptionInput(clip, language: language)
        return switch service.kind {
        case ProviderKind.whisper.id: try await run(WhisperServer(), speech, service, external, onSend)
        default: try await run(AudioTranscriptions(), speech, service, external, onSend)
        }
    }
    /// 确认一次、发一次。重发是再调用一次 `transcribe`，重新确认。
    private func run<A: ExternalAdapter>(_ adapter: A, _ speech: TranscriptionInput, _ service: ServiceConfiguration, _ external: ExternalClient,
                                         _ onSend: @MainActor () -> Void) async throws(ActionError) -> TranscriptionOutcome where A.Input == TranscriptionInput, A.Reader.Output == String {
        let call = ExternalCall(adapter, input: speech, service: service.id, alternative: "重录")
        do throws(ExternalError) {
            guard case .approved(let approval) = try await external.confirm(call) else { return .rerecord }
            onSend()
            return .text(try await external.send(call, approval: approval))
        } catch {
            let text = error.text(service: service.name, purpose: .transcribe)
            switch error {
            case .cancelled, .disabled: throw error.actionError(service: service.name, purpose: .transcribe)
            case .noReply:   // 「没收到完整结果」与「服务可能已处理过」分两行
                let lines = text.split(separator: "，", maxSplits: 1).map(String.init)
                return .failed(title: lines[0], detail: lines.dropFirst().first, canResend: true)
            default: return .failed(title: text, detail: nil, canResend: true)
            }
        }
    }
}
