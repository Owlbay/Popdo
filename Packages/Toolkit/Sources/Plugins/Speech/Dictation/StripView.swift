import AppKit
import Look
import SwiftUI
import Words

/// 浮条与结果面板的按钮。`FloatingBarButton` 之外还要两种：主按钮带图标，次要按钮不带底色。
final class PanelButton: FloatingBarButton {
    enum Look: Equatable { case primary, plain, bare, icon }
    private let look: Look, caption: String
    init(_ look: Look, _ title: String, name: String? = nil, symbol: String? = nil, run: @escaping () -> Void) {
        self.look = look; caption = title
        switch look {
        case .primary, .plain: super.init(name ?? title, title: title, isPrimary: look == .primary, height: 28, run: run)
        case .bare, .icon: super.init(name ?? title, symbol: symbol ?? "circle", run: run)
        }
        if look == .bare { self.title = title; font = .systemFont(ofSize: 13, weight: .medium) }
        guard look != .icon else { if symbol == "stop.fill" { image = Self.icon("stop.fill") }; return }
        image = symbol.flatMap(Self.leading)
        imagePosition = image == nil ? .noImage : .imageLeading
        imageHugsTitle = true
    }
    /// 图标与字之间留 6 点；`NSButton` 自己只给 1 点，也没有地方调，所以画在图里。
    private static func leading(_ symbol: String) -> NSImage? {
        guard let icon = icon(symbol) else { return nil }
        let image = NSImage(size: CGSize(width: icon.size.width + 6, height: icon.size.height), flipped: false) { _ in icon.draw(in: CGRect(origin: .zero, size: icon.size)); return true }
        image.isTemplate = true
        return image
    }
    /// 停止的方块比别的符号显大，单独缩小。
    private static func icon(_ symbol: String) -> NSImage? {
        NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: symbol == "stop.fill" ? 9 : 13, weight: .regular))
    }
    override var intrinsicContentSize: NSSize {
        if look == .icon { return NSSize(width: 30, height: 32) }
        let words = ceil(NSAttributedString(string: caption, attributes: [.font: NSFont.systemFont(ofSize: 13, weight: .medium)]).size().width)
        return NSSize(width: words + 24 + (image.map { ceil($0.size.width) } ?? 0), height: 28)
    }
    override var corner: CGFloat { 7 }
}
/// 放进 SwiftUI 排版。键盘轮转要的是真的 `NSControl`。
struct PanelButtonView: NSViewRepresentable {
    let look: PanelButton.Look, title: String
    var name: String?, symbol: String?
    var isEnabled = true
    let run: () -> Void
    final class Coordinator { var run: () -> Void = {} }
    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeNSView(context: Context) -> PanelButton {
        let relay = context.coordinator
        return PanelButton(look, title, name: name, symbol: symbol) { relay.run() }
    }
    func updateNSView(_ button: PanelButton, context: Context) { context.coordinator.run = run; button.isEnabled = isEnabled }
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: PanelButton, context: Context) -> CGSize? { nsView.intrinsicContentSize }
}
extension PanelButtonView { var identified: some View { id("\(look)\(title)\(symbol ?? "")") } }   // 换了字就重做一个

/// 第一下点击就算数：浮条不拿键盘，普通的 SwiftUI 宿主会把第一下用来激活窗口。
final class PanelHost<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// 收音与转写的浮条。
struct StripView: View {
    let model: PanelModel

    var body: some View {
        switch model.state.strip {
        case .listening(let state): frame(state.draft) { listening(state) }
        case .transcribing(let draft): frame(draft) {
            ProgressView().controlSize(.small).frame(width: 18, height: 18).accessibilityHidden(true)
            words(tr("正在转写"))
            Spacer(minLength: 0)
            cancel
        }
        default: EmptyView()
        }
    }
    private func frame(_ draft: String, @ViewBuilder _ row: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if !draft.isEmpty {
                Text(draft).font(.system(size: 15)).lineSpacing(4).foregroundStyle(.quiet)
                    .lineLimit(4).truncationMode(.head)   // 长了只留最近说的
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(EdgeInsets(top: 13, leading: 16, bottom: 5, trailing: 16))
                    .accessibilityAddTraits(.updatesFrequently)
            }
            HStack(spacing: 10, content: row).padding(EdgeInsets(top: 0, leading: 12, bottom: 0, trailing: 8)).frame(height: 48)
        }
        .frame(width: Self.width(hasDraft: !draft.isEmpty))
    }
    /// 按住时那一行里「松开停止」和倒数都不能缩。译文放不下就整条加宽；按最长的那种状态算，收音中途和转写时宽度都不跳。
    static func width(hasDraft: Bool) -> CGFloat {
        func measure(_ text: String, _ weight: NSFont.Weight) -> CGFloat { ceil((text as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 13, weight: weight)]).width) }
        let base: CGFloat = hasDraft ? 420 : 340
        // 时长那一格取开头的「正在听」与倒数里宽的那个。
        let clock = max(measure(Wording.clock(0).text, .medium), measure(Wording.clock(Wording.limit - Wording.countdown + 1).text, .semibold))
        let words = measure(tr("松开停止"), .medium) + clock
        // 两样加起来不超过这么宽时（中文），照画板的宽度。
        if words <= 108 { return base }
        // 其余的宽：图标、波形、按钮与间距。有草稿时波形长。
        return max(base, words + (hasDraft ? 321 : 231))
    }

    @ViewBuilder private func listening(_ state: PanelState.Listening) -> some View {
        let clock = Wording.clock(state.seconds)
        Image(systemName: "mic").font(.system(size: 14, weight: .medium)).foregroundStyle(.white)
            .frame(width: 28, height: 28)
            .background(.recordingRed, in: .circle)
            .accessibilityElement().accessibilityLabel(tr("正在收音"))
        WaveView(levels: state.levels, bars: state.draft.isEmpty ? 12 : PanelState.Listening.bars)
        words(clock.text).monospacedDigit().fontWeight(clock.isUrgent ? .semibold : .medium)
            .foregroundStyle(clock.isUrgent ? AnyShapeStyle(.failure) : AnyShapeStyle(.primary))
        Spacer(minLength: 0)
        if state.isHold {
            words(tr("松开停止"))
            // 窄条里两个图标钮挨近些，倒数时才放得下。
            PanelButtonView(look: .icon, title: tr("停止"), symbol: "stop.fill") { model.send(.stop) }.padding(.trailing, state.draft.isEmpty ? -6 : 0)
        } else if let key = state.key {
            // 窄条里放不下长组合时只留动词。
            ViewThatFits(in: .horizontal) { stop(Wording.stop(key), nil); stop(tr("停止"), "stop.fill") }.layoutPriority(-1)
        } else { stop(tr("停止"), "stop.fill") }
        cancel
    }
    private func stop(_ title: String, _ symbol: String?) -> some View {
        PanelButtonView(look: .primary, title: title, name: tr("停止"), symbol: symbol) { model.send(.stop) }.identified
    }
    private func words(_ text: String) -> some View { Text(text).font(.system(size: 13, weight: .medium)).lineLimit(1).fixedSize() }
    private var cancel: some View { PanelButtonView(look: .icon, title: tr("取消"), symbol: "xmark") { model.send(.cancel) } }
}

/// 最近几下的音量，从左往右填，满了往左推。没到的是一排点。
struct WaveView: View {
    let levels: [Double], bars: Int
    var body: some View {
        let shown = levels.suffix(bars)
        HStack(spacing: 3) {
            ForEach(0..<bars, id: \.self) { index in
                let level = index < shown.count ? shown[shown.startIndex + index] : nil
                Capsule().fill(level == nil ? AnyShapeStyle(.quaternary) : AnyShapeStyle(.primary)).frame(width: 3, height: max(3, (level ?? 0) * 24))
            }
        }
        .frame(height: 24).accessibilityHidden(true)
    }
}
