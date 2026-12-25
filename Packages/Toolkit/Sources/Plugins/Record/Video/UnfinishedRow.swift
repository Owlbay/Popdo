import Contracts
import Foundation
import Look
import RecordCommon
import SwiftUI
import Words

/// 功能页上「没录完的视频」一块；没有就不出现。组件关着时照常显示，点「恢复…」先去开启。
public struct UnfinishedRow: View {
    private let context: SettingsContext
    @State private var usage: (count: Int, bytes: Int64)
    public init(_ context: SettingsContext) { self.context = context; _usage = State(initialValue: Self.usage(context)) }

    static func usage(_ context: SettingsContext) -> (count: Int, bytes: Int64) {
        context.folder(.recovery).map { ClipLibrary.usage(of: $0, except: (context.liveInstance() as? RecordVideo)?.busy ?? []) } ?? (0, 0)
    }
    static func recover(_ context: SettingsContext) async {
        guard context.isEnabled else { return context.reveal.reveal(.component("record.video")) }
        do throws(ActionError) { try await context.perform(RecordVideo.recover) } catch { await context.prompts.explain(error) }
    }
    public var body: some View {
        Group {
            if usage.count > 0 {
                CardGroup {
                    SettingsRow(.item, tr("没录完的视频")) {
                        Button(tr("恢复…")) { Task { await Self.recover(context); usage = Self.usage(context) } }.accessibilityIdentifier("record.recover")
                    } detail: { Text(tr("\(usage.count) 个，\(Words.size(usage.bytes))")) }
                }
            }
        }
        .task {
            // 录完、恢复、存走都会让这个数变。
            let (changes, sent) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
            let watch = context.changes.observe { sent.yield() }
            defer { watch.cancel() }
            for await _ in changes { usage = Self.usage(context) }
        }
    }
}
