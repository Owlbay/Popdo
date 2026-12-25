import AppKit
import AVFoundation
import Contracts
import Look
import Words

/// 结果窗里的播放。没在播放时没有定时器，也不解码。
@MainActor public final class ClipPlayer {
    public let player: AVPlayer
    public let duration: Duration
    /// 播放、暂停、位置、静音变化时调用。
    public var onChange: () -> Void = {}
    public private(set) var isPlaying = false
    public private(set) var position = Duration.zero
    private var watch: Any?, ended: (any NSObjectProtocol)?

    public init(_ video: LocalVideo, duration: Duration) {
        player = AVPlayer(playerItem: AVPlayerItem(asset: video.asset))
        player.preventsDisplaySleepDuringVideoPlayback = false
        self.duration = duration
        ended = NotificationCenter.default.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification, object: player.currentItem, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.reachedEnd() } }
    }
    public var isMuted: Bool { get { player.isMuted } set { player.isMuted = newValue; onChange() } }
    public func toggle() { isPlaying ? pause() : play() }
    public func play() {
        guard !isPlaying else { return }
        if position >= duration { seek(to: .zero) }   // 播完了再按就从头来
        isPlaying = true
        watch = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 20), queue: .main) { [weak self] time in
            MainActor.assumeIsolated { if let self, self.isPlaying { self.position = min(Duration(time), self.duration); self.onChange() } }
        }
        player.play()
        onChange()
    }
    public func pause() {
        guard isPlaying else { return }
        isPlaying = false
        player.pause()
        if let watch { player.removeTimeObserver(watch) }
        watch = nil
        onChange()
    }
    public func seek(to time: Duration) {
        position = max(.zero, min(time, duration))
        player.seek(to: CMTime(position), toleranceBefore: .zero, toleranceAfter: .zero)
        onChange()
    }
    private func reachedEnd() { pause(); position = duration; onChange() }
    /// 关窗时调用，放掉文件。
    public func close() {
        pause()
        if let ended { NotificationCenter.default.removeObserver(ended) }
        ended = nil
        player.replaceCurrentItem(with: nil)
    }
}
/// 画面。
public final class PlayerView: NSView {
    private let video = AVPlayerLayer()
    public init(_ player: AVPlayer) {
        super.init(frame: .zero)
        wantsLayer = true
        video.player = player
        video.videoGravity = .resizeAspect
        video.cornerRadius = 10; video.masksToBounds = true
        layer?.addSublayer(video)
        setAccessibilityElement(true); setAccessibilityRole(.image); setAccessibilityLabel(tr("录到的画面"))
    }
    @available(*, unavailable) public required init?(coder: NSCoder) { fatalError() }
    public override func layout() {
        super.layout()
        CATransaction.begin(); CATransaction.setDisableActions(true)
        video.frame = bounds
        CATransaction.commit()
    }
}

/// 播放条：播放、现在、进度、总长、音量。
public final class PlaybackBar: NSView {
    public static let height: CGFloat = 52
    private let clip: ClipPlayer
    private let play: FloatingBarButton, pause: FloatingBarButton, sound: FloatingBarButton, muted: FloatingBarButton
    private let now = recordLabel("00:00", 12), total: NSTextField, slider = NSSlider()

    public init(_ clip: ClipPlayer, hasAudio: Bool) {
        self.clip = clip
        play = FloatingBarButton(tr("播放"), symbol: "play.fill", key: tr("空格")) { [unowned clip] in clip.toggle() }
        pause = FloatingBarButton(tr("暂停"), symbol: "pause.fill", key: tr("空格")) { [unowned clip] in clip.toggle() }
        sound = FloatingBarButton(tr("静音"), symbol: "speaker.wave.2") { [unowned clip] in clip.isMuted = true }
        muted = FloatingBarButton(tr("取消静音"), symbol: "speaker.slash") { [unowned clip] in clip.isMuted = false }
        total = recordLabel(clip.duration.clockText, 12, .regular, .quiet)
        super.init(frame: .zero)
        slider.cell = ThinSliderCell()
        slider.minValue = 0; slider.maxValue = max(0.001, clip.duration.seconds)
        slider.isContinuous = true
        slider.target = self; slider.action = #selector(moved)
        slider.setAccessibilityLabel(tr("播放位置"))
        slider.heightAnchor.constraint(equalToConstant: 32).isActive = true
        slider.setContentHuggingPriority(.init(1), for: .horizontal)
        let row = NSStackView(views: [play, pause, now, slider, total] + (hasAudio ? [sound, muted] : []))
        row.spacing = 8
        row.setCustomSpacing(14, after: now); row.setCustomSpacing(14, after: slider)
        row.edgeInsets = NSEdgeInsets(top: 0, left: 10, bottom: 0, right: hasAudio ? 16 : 24)
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([row.leadingAnchor.constraint(equalTo: leadingAnchor), row.trailingAnchor.constraint(equalTo: trailingAnchor),
                                     row.topAnchor.constraint(equalTo: topAnchor), row.bottomAnchor.constraint(equalTo: bottomAnchor)])
        clip.onChange = { [weak self] in self?.update() }
        update()
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
    @objc private func moved() { clip.seek(to: .seconds(slider.doubleValue)) }
    private func update() {
        let focused = window?.firstResponder as? NSView
        play.isHidden = clip.isPlaying; pause.isHidden = !clip.isPlaying
        sound.isHidden = clip.isMuted; muted.isHidden = !clip.isMuted
        now.stringValue = clip.position.clockText
        slider.doubleValue = clip.position.seconds
        slider.setAccessibilityValueDescription(tr("\(clip.position.clockText)，共 \(clip.duration.clockText)"))
        // 换了图标的是另一个按钮，焦点跟过去。
        for (from, to) in [(play, pause), (sound, muted)] where focused != nil {
            if focused === from, from.isHidden { window?.makeFirstResponder(to) } else if focused === to, to.isHidden { window?.makeFirstResponder(from) }
        }
    }
}
/// 4 点高的细条与 16 点的白圆钮。拖动、按键与旁白仍是系统滑块的。
private final class ThinSliderCell: NSSliderCell {
    private var track: CGRect { CGRect(x: 8, y: ((controlView?.bounds.height ?? 0) - 4) / 2, width: (controlView?.bounds.width ?? 0) - 16, height: 4) }
    override func barRect(flipped: Bool) -> NSRect { track }
    override func knobRect(flipped: Bool) -> NSRect {
        let part = maxValue > minValue ? (doubleValue - minValue) / (maxValue - minValue) : 0
        return CGRect(x: track.minX + track.width * part - 8, y: track.midY - 8, width: 16, height: 16)
    }
    override func drawBar(inside rect: NSRect, flipped: Bool) {
        let whole = CGRect(x: 0, y: track.minY, width: track.width + 16, height: 4), done = CGRect(x: 0, y: whole.minY, width: knobRect(flipped: flipped).midX, height: 4)
        for (rect, color) in [(whole, NSColor.controlStrong), (done, .quiet)] { color.setFill(); NSBezierPath(roundedRect: rect, xRadius: 2, yRadius: 2).fill() }
    }
    override func drawKnob(_ rect: NSRect) {
        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowColor = .black.withAlphaComponent(0.3); shadow.shadowBlurRadius = 3; shadow.shadowOffset = CGSize(width: 0, height: -1)
        shadow.set()
        let circle = NSBezierPath(ovalIn: rect.insetBy(dx: 0.5, dy: 0.5))
        NSColor.white.setFill(); circle.fill()
        NSGraphicsContext.restoreGraphicsState()
        NSColor.black.withAlphaComponent(0.18).setStroke(); circle.lineWidth = 1; circle.stroke()
    }
}
