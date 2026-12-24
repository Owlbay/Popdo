import ExternalRequests
import Foundation
import Providers
import SpeechCommon

/// 要转写的一段：编好的 WAV 与语言代码。
struct TranscriptionInput: Sendable, Equatable {
    let audio: ReviewAudio
    /// 协议要的两字母代码，如 `zh`。
    let language: String

    /// - Parameter language: BCP-47，如 `zh-CN`。
    init(_ clip: AudioClip, language: String) {
        audio = ReviewAudio(data: clip.wav(), seconds: Double(clip.samples.count) / Double(AudioClip.sampleRate), levels: Self.levels(clip.samples))
        self.language = Self.code(language)
    }
    /// 粤语、吴语没有两字母代码，归到中文；挪威语这类接口认的是 `no`。
    static func code(_ language: String) -> String {
        let code = Locale.Language(identifier: language).languageCode?.identifier ?? language
        return ["yue": "zh", "wuu": "zh", "nb": "no"][code] ?? code
    }
    /// 每 0.1 秒一个音量，与收音时的波形同一把尺：−50 dB 以下算安静，−10 dB 到顶。
    private static func levels(_ samples: [Int16]) -> [Double] {
        let stride = AudioClip.sampleRate / 10
        return Swift.stride(from: 0, to: samples.count, by: stride).map { start in
            let part = samples[start..<min(start + stride, samples.count)]
            let energy = part.reduce(0.0) { $0 + Double($1) * Double($1) } / Double(part.count)
            return energy == 0 ? 0 : min(1, max(0, (20 * log10(energy.squareRoot() / 32768) + 50) / 40))
        }
    }
    fileprivate func draft(path: String, model: String? = nil, notes: [ReviewRow] = [], fee: ServiceFee) -> RequestDraft {
        let fields = [("model", model), ("language", language), ("response_format", "json")].compactMap { name, value in value.map { (name: name, value: $0) } }
        // 确认框写的是真正发出去的那个代码的名字，不是设置里带地区的那一个。
        let name = Locale(identifier: "zh-Hans").localizedString(forLanguageCode: language) ?? language
        return RequestDraft(path: path, body: Multipart.body(wav: audio.data, fields: fields), content: .audio(audio),
                            details: notes + [ReviewRow("语言", name)], fee: fee, timeout: .seconds(30))
    }
}

/// 本机 whisper.cpp 的 `/inference`。没有鉴权；用哪个模型由它启动时决定，请求和返回里都没有，确认框照实写。
struct WhisperServer: ExternalAdapter {
    func draft(_ input: TranscriptionInput, for service: ServiceConfiguration) throws(ExternalError) -> RequestDraft {
        input.draft(path: "inference", notes: [ReviewRow("模型", "由服务决定")], fee: .byService)
    }
    func authentication(for draft: RequestDraft, service: ServiceConfiguration, secret: Secret?, at date: Date) throws(ExternalError) -> Authentication { Authentication() }
    func reader() -> WholeResponse<String> { WholeResponse(Transcript.text) }
}

/// 模型接口的 `/v1/audio/transcriptions`。
struct AudioTranscriptions: ExternalAdapter {
    func draft(_ input: TranscriptionInput, for service: ServiceConfiguration) throws(ExternalError) -> RequestDraft {
        guard let model = service.model, !model.isEmpty else { throw .unsuitable("没有选模型") }
        return input.draft(path: service.endpoint.modelPath("audio/transcriptions"), model: model, fee: service.endpoint.isLoopback ? .byService : .metered)
    }
    func authentication(for draft: RequestDraft, service: ServiceConfiguration, secret: Secret?, at date: Date) throws(ExternalError) -> Authentication { .bearer(secret) }
    func reader() -> WholeResponse<String> { WholeResponse(Transcript.text) }
}

/// 两种接口返回的都是 `{"text": …}`。
private struct Transcript: Decodable {
    var text: String
    /// 没有文字是空串，不是出错。
    static func text(_ data: Data) throws -> String {
        // whisper.cpp 每段一行，没有人声的那一段写成 [BLANK_AUDIO]。换行不是说话人的意思：挨着中文、日文就直接接上，别的文字空一格。
        try JSONDecoder().decode(Self.self, from: data).text.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty && $0 != "[BLANK_AUDIO]" }
            .reduce(into: "") { whole, line in
                if let last = whole.last, let first = line.first, !isUnspaced(last), !isUnspaced(first) { whole += " " }
                whole += line
            }
    }
    /// 汉字、假名与全角标点，词之间不空格。谚文不在内：韩文分词要空格。
    private static func isUnspaced(_ character: Character) -> Bool {
        switch character.unicodeScalars.first!.value {
        case 0x2E80...0x312F, 0x3190...0x9FFF, 0xF900...0xFAFF, 0xFE30...0xFE4F, 0xFF00...0xFF9F, 0x20000...0x3FFFF: true
        default: false
        }
    }
}

extension ProviderSupport {
    public static let whisperTranscription = ProviderSupport(.whisper, for: .transcribe, adapter: WhisperServer(), sample: { sample })
    public static let modelTranscription = ProviderSupport(.model, for: .transcribe, adapter: AudioTranscriptions(), sample: { sample })
    /// 测试用的合成录音：两秒的提示音，不含人声。它只证明对方收得下录音、按约定返回，证明不了听得准。
    private static var sample: TranscriptionInput {
        TranscriptionInput(AudioClip(samples: (0..<2 * AudioClip.sampleRate).map { Int16(8000 * sin(Double($0) * 2 * .pi * 440 / Double(AudioClip.sampleRate))) }), language: "zh-CN")
    }
}
