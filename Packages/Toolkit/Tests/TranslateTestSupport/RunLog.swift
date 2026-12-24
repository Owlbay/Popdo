import ToolkitTestSupport
import TranslateCommon

/// 收着一次翻译的全部事件。
@MainActor public final class RunLog {
    public private(set) var events: [TranslationEvent] = [], isOver = false
    public let run: any TranslationRun
    public init(_ run: any TranslationRun) {
        self.run = run
        Task { for await event in run.events { events.append(event) }; isOver = true }
    }
    public func reaches(_ expected: TranslationEvent...) async -> Bool { await eventually { self.events == expected } }
}
