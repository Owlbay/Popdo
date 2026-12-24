import AVFoundation
import Contracts
import Foundation
import Speech
import SpeechCommon

enum SpeechSupport { case ready, unsupported, unavailable }
/// 草稿只供边说边看，不交付（MIC-02）。
enum SpeechUpdate: Equatable { case draft(String), final(String), failed }

/// 只在这台电脑上识别。
@MainActor protocol SpeechEngine: AnyObject {
    /// 系统列出的全部语言，不表示这台电脑上都能用。只读名单，不建识别器。
    var languages: [String] { get }
    /// 每次开始前现查：能力随这台电脑已装的语言变。
    func support(_ language: String) -> SpeechSupport
    /// 调用前已查过 `support`。回调在主线程，`cancel()` 之后可能还有迟到的。
    func begin(_ language: String, update: @escaping @MainActor (SpeechUpdate) -> Void) throws(ActionError) -> any SpeechTask
}
protocol SpeechTask: AnyObject, Sendable {
    /// 在采集队列上调用。
    func append(_ samples: [Int16])
    /// 声音给完了，等最终结果。
    func finish()
    func cancel()
}

final class AppleSpeechEngine: SpeechEngine {
    /// 测试换成不建真任务的替身，核对交给系统的到底是什么请求。
    var recognizer: (String) -> SFSpeechRecognizer? = { SFSpeechRecognizer(locale: Locale(identifier: $0)) }
    var languages: [String] { SFSpeechRecognizer.supportedLocales().map { $0.identifier(.bcp47) }.sorted() }

    func support(_ language: String) -> SpeechSupport {
        guard let recognizer = recognizer(language), recognizer.supportsOnDeviceRecognition else { return .unsupported }
        return recognizer.isAvailable ? .ready : .unavailable
    }
    func begin(_ language: String, update: @escaping @MainActor (SpeechUpdate) -> Void) throws(ActionError) -> any SpeechTask {
        // 只写 `requiresOnDeviceRecognition` 不足以保证不联网，不支持时根本不建任务。
        guard let recognizer = recognizer(language), recognizer.supportsOnDeviceRecognition,
              let format = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: Double(AudioClip.sampleRate), channels: 1, interleaved: true)
        else { throw .failed(.internalError, Tip.unsupported.text) }
        recognizer.queue = .main
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = true
        request.taskHint = .dictation
        request.addsPunctuation = true
        let work = recognizer.recognitionTask(with: request) { result, error in
            let text = result?.bestTranscription.formattedString ?? "", isFinal = result?.isFinal == true, isEmpty = result == nil
            MainActor.assumeIsolated { update(isFinal ? .final(text) : error != nil || isEmpty ? .failed : .draft(text)) }
        }
        return Task(recognizer: recognizer, request: request, work: work, format: format)
    }

    /// 识别请求允许从别的线程追加声音；其余几样只创建、不改，留着是因为识别期间要有人持有。
    private final class Task: SpeechTask, @unchecked Sendable {
        private let recognizer: SFSpeechRecognizer, request: SFSpeechAudioBufferRecognitionRequest, work: SFSpeechRecognitionTask, format: AVAudioFormat
        init(recognizer: SFSpeechRecognizer, request: SFSpeechAudioBufferRecognitionRequest, work: SFSpeechRecognitionTask, format: AVAudioFormat) {
            self.recognizer = recognizer; self.request = request; self.work = work; self.format = format
        }
        func append(_ samples: [Int16]) {
            guard !samples.isEmpty, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)) else { return }
            buffer.frameLength = buffer.frameCapacity
            samples.withUnsafeBufferPointer { buffer.int16ChannelData![0].update(from: $0.baseAddress!, count: samples.count) }
            request.append(buffer)
        }
        func finish() { request.endAudio() }
        func cancel() { request.endAudio(); work.cancel() }
    }
}

/// 从用户的系统语言对到识别器认得的写法，如 zh-Hans-CN 对到 zh-CN。
enum Languages {
    /// 同一种语言、同一种文字里，先找同地区的，再找这种语言最常见的地区。
    static func match(_ preferred: String, in supported: [String]) -> String? {
        func full(_ id: String) -> Locale.Language { Locale.Language(identifier: Locale.Language(identifier: id).maximalIdentifier) }
        let wanted = full(preferred), near = supported.filter { full($0).languageCode == wanted.languageCode && full($0).script == wanted.script }.sorted()
        let home = full([wanted.languageCode?.identifier, wanted.script?.identifier].compactMap(\.self).joined(separator: "-")).region
        return near.first { full($0).region == wanted.region } ?? near.first { full($0).region == home } ?? near.first
    }
    /// 按系统语言的次序取第一个能在这台电脑上识别的。
    @MainActor static func standard(_ preferred: [String], _ engine: any SpeechEngine) -> String? {
        let supported = engine.languages
        return preferred.lazy.compactMap { match($0, in: supported) }.first { engine.support($0) != .unsupported }
    }
    /// 外接转写用：不问系统识别器，只把写法化简，如 zh-Hans-CN 化成 zh-CN。
    static func plain(_ preferred: String?) -> String {
        guard let preferred else { return "zh-CN" }
        let language = Locale.Language(identifier: Locale.Language(identifier: preferred).maximalIdentifier)
        return [language.languageCode?.identifier, language.region?.identifier].compactMap(\.self).joined(separator: "-")
    }
}
