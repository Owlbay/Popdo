import AppKit
import Look
import OCRCommon

/// 右栏顶上的一条状态：现在怎样，下一步能做什么。纯数据，由 `ReviewModel` 的状态推出来。
struct ReviewStrip: Equatable {
    enum Lead: Equatable { case none, busy, progress(Double), warning, failure }
    enum Act: Equatable {
        case cancel, stop, retry, send, narrow, useSystem, dismiss, again, recognize
        var title: String {
            switch self {
            case .cancel: Wording.cancel
            case .stop: Wording.stop
            case .retry: Wording.retry
            case .send: Wording.send
            case .narrow: Wording.narrow
            case .useSystem: Wording.useSystem
            case .dismiss: Wording.dismiss
            case .again: Wording.again
            case .recognize: Wording.recognize
            }
        }
        /// 只画一个叉的，名字在旁白与悬停提示里。
        var isCross: Bool { self == .cancel || self == .dismiss }
    }
    var lead: Lead, text: String, acts: [Act] = []
}
extension ReviewModel {
    var strip: ReviewStrip? {
        switch phase {
        case .unsent: return .init(lead: .none, text: Wording.unsent, acts: [.send])
        case .recognizing(let done, let total):
            if !engine.info.isOnDevice { return .init(lead: .busy, text: engine.info.title, acts: [.stop]) }
            if total >= OcrRuns.long { return .init(lead: .progress(Double(done) / Double(total)), text: Wording.progress(done, total), acts: [.cancel]) }
            return .init(lead: .busy, text: Wording.recognizing, acts: [.cancel])
        case .failed(.tooLarge(let bytes, let limit)): return .init(lead: .failure, text: Wording.tooLarge(bytes, limit: limit), acts: [.narrow, .useSystem])
        case .failed(.unavailable(let service)): return .init(lead: .failure, text: Wording.unavailable(service))
        case .failed(.service(let text)): return .init(lead: .failure, text: text, acts: [.retry])
        case .failed: return .init(lead: .failure, text: Wording.failed, acts: [.retry, .dismiss])
        case .changed: return .init(lead: .warning, text: Wording.changed)
        case .stopped: return nil
        case .ready:
            if let problem { return .init(lead: .failure, text: problem, acts: [.dismiss]) }
            guard !isNoteHidden, case .uncertain(let doubt) = order else { return nil }
            return switch doubt {
            case .columns: .init(lead: .warning, text: Wording.columns, acts: picture == nil ? [.dismiss] : [.narrow, .dismiss])
            case .cut: .init(lead: .warning, text: Wording.cut, acts: [.narrow, .dismiss])
            case .seam: .init(lead: .warning, text: Wording.seam, acts: [.dismiss])
            }
        }
    }
    /// 给旁白念的：现在怎样。进度只有数字在变，不带数字。
    var spoken: String? {
        if isCopied { return Wording.copied }
        if let strip { if case .progress = strip.lead { return Wording.recognizing } else { return strip.text } }
        return phase == .ready && rows.isEmpty ? Wording.empty : nil
    }
    func act(_ act: ReviewStrip.Act) {
        switch act {
        case .cancel, .stop: stop()
        case .retry, .send, .recognize: recognize()
        case .again: break   // 只在选区里有，由 `InlineFlow` 做
        case .narrow: isCropping = true   // 已有范围时也是再拖一块，不回到整张
        case .useSystem: choose(.system)
        case .dismiss: if phase == .ready { hideNote() } else { giveUp() }
        }
    }
}

/// 窗口右栏与结果卡顶上的那一条，高 48：公共状态条贴在窗口里的样子。
final class InsetStripView: NSView {
    static let height: CGFloat = 48
    /// 结果卡的主按钮是下面的「复制文字」，这里不再给强调色。
    private let isQuiet: Bool
    private let run: (ReviewStrip.Act) -> Void
    private var strip: ReviewStrip?

    init(isQuiet: Bool = false, run: @escaping (ReviewStrip.Act) -> Void) {
        self.isQuiet = isQuiet; self.run = run
        super.init(frame: CGRect(x: 0, y: 0, width: ReviewBody.listWidth, height: Self.height))
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    func show(_ new: ReviewStrip) {
        guard new != strip else { return }
        let old = strip
        strip = new
        // 进度每走一块只改数字，按钮不重建，焦点不丢。
        if case .progress = old?.lead, case .progress = new.lead, old?.acts == new.acts, let line = subviews.first as? StatusStrip { line.content = content(new); return }
        // 换了话就换一条：就地改的话公共状态条会自己念一遍，窗口与卡已经念了。
        subviews.forEach { $0.removeFromSuperview() }
        let line: NSView
        if new.acts.contains(.stop) {   // 公共状态条的按钮不能又有图标又有字
            let own = ReviewStripView(.window, run: run)
            own.show(new)
            line = own
        } else { line = StatusStrip(content(new), kind: .inset) }
        line.frame = bounds
        line.autoresizingMask = [.width, .height]
        addSubview(line)
    }
    private func content(_ strip: ReviewStrip) -> StatusStrip.Content {
        let lead: StatusStrip.Lead = switch strip.lead {
        case .none: .blank
        case .busy: .busy
        case .progress(let value): .wideProgress(value, symbol: "arrow.down.doc")
        case .warning: .warning
        case .failure: .failure
        }
        let main = strip.acts.last { !$0.isCross }
        return .init(lead, strip.text, buttons: strip.acts.map { [run] act in
            act.isCross ? .init(act.title, symbol: "xmark") { run(act) } : .init(act.title, isPrimary: act == main && !isQuiet) { run(act) }
        })
    }
}

/// 自己画的一条，用在两处：选区里（高 44，按钮高 28，公共的那种是 32），窗口里带图标的「停止」。
final class ReviewStripView: NSView {
    enum Place {
        case window
        /// 选区里单独的一条，底板由外面给。
        case bar
    }
    private let place: Place
    private let run: (ReviewStrip.Act) -> Void
    private var strip: ReviewStrip?
    private let row = NSStackView(), label = NSTextField(labelWithString: "")
    private var bar: NSProgressIndicator?

    init(_ place: Place, run: @escaping (ReviewStrip.Act) -> Void) {
        self.place = place; self.run = run
        let isBar = place == .bar
        super.init(frame: CGRect(x: 0, y: 0, width: ReviewBody.listWidth, height: isBar ? FloatingBar.height : InsetStripView.height))   // 宽从零开始时，里面的约束放不下
        wantsLayer = true
        layer?.cornerRadius = 10
        label.font = .monospacedDigitSystemFont(ofSize: 13, weight: .regular)
        label.lineBreakMode = .byTruncatingTail
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        row.alignment = .centerY
        row.spacing = isBar ? 2 : 9
        row.edgeInsets = NSEdgeInsets(top: 0, left: 14, bottom: 0, right: isBar ? FloatingBar.inset : 10)
        row.frame = bounds
        row.autoresizingMask = [.width, .height]
        addSubview(row)
        setAccessibilityElement(true); setAccessibilityRole(.group)
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() { layer?.backgroundColor = place == .bar ? nil : NSColor.card.cgColor }

    func show(_ new: ReviewStrip) {
        guard new != strip else { return }
        let old = strip
        strip = new
        label.stringValue = new.text; label.toolTip = new.text
        setAccessibilityLabel(new.text)
        // 进度每走一块只改数字，按钮不重建，焦点不丢。
        if case .progress(let value) = new.lead, let bar, new.acts == old?.acts { bar.doubleValue = value; return }
        bar = nil
        row.arrangedSubviews.forEach { $0.removeFromSuperview() }
        if case .progress = new.lead { row.addArrangedSubview(icon("arrow.down.doc", .labelColor)) }   // 画板 LangStatesOcr 的长图标记
        if let mark = mark(new.lead) { row.addArrangedSubview(mark) }
        if !new.text.isEmpty { row.addArrangedSubview(label) }
        if place == .bar { for view in row.arrangedSubviews.dropLast() { row.setCustomSpacing(9, after: view) } }   // 文字框自带 2 点空
        let room = NSView()
        room.setContentHuggingPriority(.init(1), for: .horizontal)
        if bar == nil { row.addArrangedSubview(room) }
        for act in new.acts {
            let isLast = act == new.acts.last(where: { !$0.isCross })
            row.addArrangedSubview(act.isCross ? FloatingBarButton(act.title, symbol: "xmark") { [run] in run(act) }
                : LabelButton(act.title, symbol: act == .stop ? "stop.fill" : nil, isPrimary: isLast && act != .stop, height: 28) { [run] in run(act) })
        }
    }
    private func icon(_ symbol: String, _ color: NSColor) -> NSView {
        let view = NSImageView(image: NSImage(systemSymbolName: symbol, accessibilityDescription: nil)!.withSymbolConfiguration(.init(pointSize: 14, weight: .regular))!)
        view.contentTintColor = color
        view.setAccessibilityElement(false)
        return view
    }
    private func mark(_ lead: ReviewStrip.Lead) -> NSView? {
        let indicator = NSProgressIndicator()
        indicator.controlSize = .small
        switch lead {
        case .none: return nil
        case .warning: return icon("exclamationmark.triangle", .warning)
        case .failure: return icon("exclamationmark.triangle", .failure)
        case .busy:
            indicator.style = .spinning
            indicator.startAnimation(nil)
            indicator.setAccessibilityElement(false)
        case .progress(let value):
            indicator.isIndeterminate = false
            indicator.maxValue = 1; indicator.doubleValue = value
            indicator.setAccessibilityLabel(Wording.progressName)
            bar = indicator
        }
        return indicator
    }
}

/// 写字的按钮，字可以随时换，前面可以带图标。
final class LabelButton: FloatingBarButton {
    private static let words = NSFont.systemFont(ofSize: 13, weight: .medium)
    private let isPrimary: Bool, height: CGFloat
    init(_ words: String, symbol: String? = nil, isPrimary: Bool, height: CGFloat = 32, run: @escaping () -> Void) {
        self.isPrimary = isPrimary; self.height = height
        super.init(words, isPrimary: isPrimary, height: height, run: run)
        if let symbol {
            image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: symbol == "stop.fill" ? 9 : 12, weight: .regular)).map(Self.spaced)
            imagePosition = .imageLeading
            imageHugsTitle = true
        }
        contentTintColor = isPrimary ? .alternateSelectedControlTextColor : .labelColor
    }
    /// 按钮自己不能调图标与字的距离，把空隙画进图标里。
    private static func spaced(_ icon: NSImage) -> NSImage {
        let image = NSImage(size: NSSize(width: icon.size.width + 4, height: icon.size.height), flipped: false) { icon.draw(in: CGRect(origin: .zero, size: CGSize(width: $0.width - 4, height: $0.height))); return true }
        image.isTemplate = true
        return image
    }
    /// 旁白与提示一起换。
    /// - Parameter full: 按钮上写不下的完整说法，只给旁白与悬停提示。
    func say(_ words: String, full: String? = nil) {
        guard title != words else { return }
        attributedTitle = NSAttributedString(string: words, attributes: [.font: Self.words, .foregroundColor: isPrimary ? NSColor.alternateSelectedControlTextColor : .labelColor])
        cell?.setAccessibilityLabel(full ?? words)
        toolTip = full ?? words
        invalidateIntrinsicContentSize()
    }
    override var intrinsicContentSize: NSSize {
        NSSize(width: ceil(NSAttributedString(string: title, attributes: [.font: Self.words]).size().width) + 24 + (image == nil ? 0 : 21), height: height)
    }
}
