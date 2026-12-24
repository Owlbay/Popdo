import Contracts
import SpeechCommon
import SpeechInsert

extension Registration {
    /// 把听写的文字写进别的应用。只是一项能力，没有自己的开关：听写领到它才有「插入」。
    static let speechInsert = Registration(services: { app in app.capabilities.register(.textInsertion) { SystemTextInsertion(owner: $0) } })
}
