import AppKit
import AVFoundation
import ExternalRequests
import Look
import SwiftUI
import Words

/// 发送前的确认框（画板 LangConfirm、MicSend）。文字全部来自 `RequestSummary`，这里不加一句。
struct RequestReviewView: View {
    let summary: RequestSummary
    let answer: (ReviewChoice) -> Void
    @State private var remembers = false
    /// 内容和每一行再长都只在自己的位置里滚动，底部的按钮始终按得到，费用也不会被挤走。高度正好露出半行字，看得出下面还有。
    static let contentLimit: CGFloat = 250, rowLimit: CGFloat = 72

    private var isAudio: Bool { if case .audio = summary.content { true } else { false } }

    var body: some View {
        VStack(alignment: .leading, spacing: isAudio ? 16 : 14) {
            HStack(spacing: 14) {
                if !isAudio {
                    Image(systemName: summary.hasModel ? "cube" : "server.rack").font(.system(size: 20))
                        .frame(width: 44, height: 44).background(.fill.tertiary, in: .rect(cornerRadius: 10)).accessibilityHidden(true)
                }
                Text(summary.title).font(.system(size: 15, weight: .semibold)).frame(minHeight: 21).accessibilityAddTraits(.isHeader)
            }
            content
            rows
            if let remember = summary.remember { Toggle(remember, isOn: $remembers).toggleStyle(.checkbox).font(.system(size: 13)).fixedSize(horizontal: false, vertical: true).frame(minHeight: 17) }
            HStack(spacing: 8) {
                if let alternative = summary.alternative { Button(alternative) { answer(.alternative) } }
                Spacer(minLength: 0)
                Button(tr("取消")) { answer(.cancel) }.keyboardShortcut(.cancelAction)
                Button(summary.confirm) { answer(remembers ? .confirmAndRemember : .confirm) }.keyboardShortcut(.defaultAction)
            }
            .controlSize(.large)
        }
        .padding(22)
        .frame(width: isAudio ? 380 : 400)
    }

    @ViewBuilder private var content: some View {
        switch summary.content {
        case .text(let text):
            capped(Self.contentLimit, Text(text).font(.system(size: 14)).lineSpacing(5.5).frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 14).padding(.vertical, 13.5))
                .background(.fill.tertiary, in: .rect(cornerRadius: 9))
        case .image(let data):
            Group {
                if let image = NSImage(data: data) {
                    // 只缩不放：小图放大了看不出实际发的是什么。
                    Image(nsImage: image).resizable().interpolation(.high).scaledToFit()
                        .frame(maxWidth: image.size.width, maxHeight: min(image.size.height, Self.contentLimit))
                        .accessibilityLabel(tr("将发送的图片"))
                }
            }
            .padding(14).frame(maxWidth: .infinity)
            .background(.fill.tertiary, in: .rect(cornerRadius: 9))
        case .audio(let audio): AudioReview(audio: audio)
        }
    }
    private func capped(_ height: CGFloat, _ text: some View) -> some View {
        ViewThatFits(in: .vertical) {
            text
            ScrollView { text }
        }
        .frame(maxHeight: height)
        .fixedSize(horizontal: false, vertical: true)
    }
    private var rows: some View {
        Grid(alignment: .topLeading, horizontalSpacing: isAudio ? 12 : 14, verticalSpacing: isAudio ? 9.5 : 10) {
            ForEach(Array(summary.rows.enumerated()), id: \.offset) { _, row in
                GridRow {
                    Text(row.title).foregroundStyle(.quiet).lineLimit(1).fixedSize().frame(minWidth: isAudio ? 44 : nil, alignment: .leading)
                    capped(Self.rowLimit, Text(row.value).frame(maxWidth: .infinity, alignment: .leading))
                }
                .accessibilityElement(children: .combine)
            }
        }
        .font(.system(size: 13)).padding(.vertical, 1)
    }
}

/// 试听与波形。
private struct AudioReview: View {
    let audio: ReviewAudio
    @State private var player = Player()

    var body: some View {
        HStack(spacing: 12) {
            Button { player.toggle(audio.data) } label: {
                Image(systemName: player.isPlaying ? "stop.fill" : "play.fill").font(.system(size: 13))
                    .frame(width: 36, height: 36).background(.page, in: .circle).contentShape(.circle)
            }
            .buttonStyle(.plain).help(player.isPlaying ? tr("停止") : tr("试听")).accessibilityLabel(player.isPlaying ? tr("停止") : tr("试听"))
            HStack(spacing: 3) {
                ForEach(Array(bars.enumerated()), id: \.offset) { _, level in Capsule().frame(width: 3, height: 5 + 19 * level) }
            }
            .frame(height: 34).accessibilityElement().accessibilityLabel(tr("录音波形"))
            // 不另放 `Spacer`，省下一份间距给更长的「12 sec」。
            Text(tr("\(Int(audio.seconds.rounded())) 秒")).font(.system(size: 13, weight: .medium)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(.leading, 8).padding(.trailing, 14).frame(height: 52)
        .background(.fill.tertiary, in: .rect(cornerRadius: 10))
        .onDisappear { player.stop() }
    }
    /// 不论录了多久都是 34 根，每根取那一段里最响的。
    private var bars: [Double] {
        let count = 34, levels = audio.levels
        guard !levels.isEmpty else { return Array(repeating: 0, count: count) }
        return (0..<count).map { bar in
            let start = bar * levels.count / count, end = max(start + 1, (bar + 1) * levels.count / count)
            return min(1, max(0, levels[start..<end].max() ?? 0))
        }
    }
}
/// 只从内存播放，不落盘。
@MainActor @Observable private final class Player: NSObject, AVAudioPlayerDelegate {
    private(set) var isPlaying = false
    @ObservationIgnored private var player: AVAudioPlayer?
    func toggle(_ data: Data) {
        if isPlaying { return stop() }
        player = try? AVAudioPlayer(data: data)
        player?.delegate = self
        isPlaying = player?.play() == true
    }
    func stop() { player?.stop(); player = nil; isPlaying = false }
    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) { Task { @MainActor in self.stop() } }
}
