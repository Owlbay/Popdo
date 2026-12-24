import Contracts
import Providers
import SpeechCommon
import SpeechExternal

extension Registration {
    /// 外接转写：whisper.cpp 与模型接口。没有自己的开关，听写领到它，设置里才有「识别」一行。
    static let speechExternal = Registration(services: { app in
        app.providers.add(.whisperTranscription)
        app.providers.add(.modelTranscription)
        app.capabilities.register(.clipTranscription) { [unowned capabilities = app.capabilities, providers = app.providers] owner in
            ExternalTranscription(context: capabilities.context(for: owner, manifest: ExternalTranscription.manifest), providers: providers)
        }
    })
}
