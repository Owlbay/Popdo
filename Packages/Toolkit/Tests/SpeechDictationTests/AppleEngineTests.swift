import Contracts
import Foundation
import Speech
@testable import SpeechDictation
import Testing

/// 真的识别引擎接假的识别器：只看它交给系统什么请求，不建真任务，因此不会要权限，也不会收音。
private final class StubRecognizer: SFSpeechRecognizer {
    nonisolated(unsafe) var isLocal = true, requests: [SFSpeechRecognitionRequest] = []
    override var supportsOnDeviceRecognition: Bool { get { isLocal } set {} }
    override var isAvailable: Bool { true }
    override func recognitionTask(with request: SFSpeechRecognitionRequest, resultHandler: @escaping (SFSpeechRecognitionResult?, (any Error)?) -> Void) -> SFSpeechRecognitionTask {
        requests.append(request)
        return SFSpeechRecognitionTask()
    }
}

@MainActor @Suite("听写：系统识别只在本机") struct AppleEngineTests {
    private func make(isLocal: Bool) throws -> (AppleSpeechEngine, StubRecognizer) {
        let stub = try #require(StubRecognizer(locale: Locale(identifier: "en-US"))), engine = AppleSpeechEngine()
        stub.isLocal = isLocal
        engine.recognizer = { _ in stub }
        return (engine, stub)
    }
    @Test("交给系统的请求写明只在本机识别") func onDevice() throws {
        let (engine, stub) = try make(isLocal: true)
        #expect(engine.support("en-US") == .ready)
        _ = try engine.begin("en-US") { _ in }
        #expect(stub.requests.count == 1 && stub.requests.allSatisfy(\.requiresOnDeviceRecognition))
    }
    @Test("本机认不了的语言：说不支持；绕过询问直接开始，也不建请求") func unsupported() throws {
        let (engine, stub) = try make(isLocal: false)
        #expect(engine.support("en-US") == .unsupported)
        #expect(throws: ActionError.failed(.internalError, Tip.unsupported.text)) { try engine.begin("en-US") { _ in } }
        #expect(stub.requests.isEmpty)
    }
    /// 上面两条只管得住这一处。别处另建一份请求，默认就会联网。
    @Test("全部代码里只有这一处建识别请求") func onlyPlace() throws {
        let sources = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appending(path: "Sources")
        let app = sources.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appending(path: "App")
        let asking = /\bSFSpeech\w*RecognitionRequest\(|\brecognitionTask\(|\b(?:SpeechAnalyzer|SpeechTranscriber|DictationTranscriber)\b/.wordBoundaryKind(.simple)   // 默认的词边界不在点号处断开
        var files = 0, found: [String] = []
        for root in [sources, app] {
            for case let file as URL in FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil)! where file.pathExtension == "swift" {
                files += 1
                found += try String(contentsOf: file, encoding: .utf8).matches(of: asking).map { "\(file.lastPathComponent) \($0.output)" }
            }
        }
        #expect(files > 50 && found == ["SpeechEngine.swift SFSpeechAudioBufferRecognitionRequest(", "SpeechEngine.swift recognitionTask("], "\(found)")
    }
}
