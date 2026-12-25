import AppKit
import AppWords
import Contracts
import Look
import SwiftUI

/// 用途的分段与它下面的功能：几个现成的用途是一片方格，「自选」是一行一个功能（画板 BaseFirstShot、BaseFirstCustom）。
struct PurposeView: View {
    let model: FirstRunModel
    @FocusState private var isFocused: Bool

    var body: some View {
        VStack(spacing: 12) {
            if model.purposes.count > 1 { segments }
            if model.purpose == .custom {
                CardGroup { ForEach(model.features) { PartsRow(model: model, feature: $0) } }
            } else {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 8) { ForEach(model.features, content: tile) }
            }
        }
    }

    /// 整组停一次焦点，左右键换。系统没开「键盘导航」时也一样。
    private var segments: some View {
        HStack(spacing: 2) {
            ForEach(model.purposes, id: \.self) { purpose in
                let isPicked = purpose == model.purpose
                Button { model.pick(purpose) } label: {
                    Text(purpose.title).font(.system(size: 13, weight: isPicked ? .medium : .regular)).fixedSize().padding(.horizontal, 4).frame(maxWidth: .infinity).frame(height: 28)
                        .background { if isPicked { RoundedRectangle(cornerRadius: 6).fill(.segment).shadow(color: .black.opacity(0.18), radius: 1.5, y: 1) } }
                        .contentShape(.rect)
                }
                .buttonStyle(.plain).focusable(false).accessibilityAddTraits(isPicked ? .isSelected : [])
            }
        }
        .padding(3).background(.control, in: .rect(cornerRadius: 9))
        .overlay { if isFocused { RoundedRectangle(cornerRadius: 12).strokeBorder(Color(nsColor: .keyboardFocusIndicatorColor), lineWidth: 3).padding(-3).allowsHitTesting(false) } }
        .focusable().focusEffectDisabled().focused($isFocused)
        .accessibilityElement(children: .contain).accessibilityLabel(tr("用途"))
        .onKeyPress(.leftArrow) { step(-1) }
        .onKeyPress(.rightArrow) { step(1) }
    }
    private func step(_ step: Int) -> KeyPress.Result {
        guard let index = model.purposes.firstIndex(of: model.purpose) else { return .ignored }
        if model.purposes.indices.contains(index + step) { model.pick(model.purposes[index + step]) }
        return .handled
    }

    /// 只展示，要改就点「自选」。
    private func tile(_ feature: PurposeFeature) -> some View {
        let isOn = model.isChosen(feature)
        return VStack(spacing: 7) {
            Image(systemName: feature.symbol).font(.system(size: 17)).frame(height: 21)
            Text(feature.title).font(.system(size: 12)).lineLimit(1)
        }
        .foregroundStyle(isOn ? Color.primary : .quiet)
        .frame(maxWidth: .infinity).frame(height: 74)
        .background(isOn ? .page : .card, in: .rect(cornerRadius: 10))
        .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(isOn ? Color.accentColor : Color(nsColor: .separatorColor), lineWidth: isOn ? 2 : 1) }
        .accessibilityElement(children: .ignore).accessibilityLabel(isOn ? tr("\(feature.title)，已选") : tr("\(feature.title)，未选"))   // 不是控件，写成 value 时读不出来
    }
}

private struct PartsRow: View {
    let model: FirstRunModel, feature: PurposeFeature
    /// 中文下是 62；别的语言按最长的功能名对齐。
    private var nameWidth: CGFloat {
        model.features.reduce(62) { max($0, ceil(($1.title as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 13, weight: .medium)]).width)) }
    }
    var body: some View {
        let isOn = model.isChosen(feature)
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: feature.symbol).font(.system(size: 13)).frame(width: 17).accessibilityHidden(true)
                Text(feature.title).font(.system(size: 13, weight: .medium)).lineLimit(1).frame(width: nameWidth, alignment: .leading)
                Wrapping(spacing: 18, lineSpacing: 6) {
                    ForEach(feature.parts) { part in
                        CheckBox(title: part.title, spoken: tr("\(feature.title)：\(part.title)"), isOn: model.isChosen(part.id)) { Task { await model.choose(part.id, on: !model.isChosen(part.id)) } }.fixedSize()
                    }
                }
            }
            .foregroundStyle(isOn ? Color.primary : .quiet)
            .padding(.vertical, 8).frame(minHeight: 38)
            if let missing = model.missing(for: feature) {
                Text(missing).font(.system(size: 12)).foregroundStyle(.quiet).padding(EdgeInsets(top: 0, leading: nameWidth + 37, bottom: 8, trailing: 0))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 14)
        .accessibilityElement(children: .contain).accessibilityLabel(feature.title)
    }
}

/// 横着排，一行放不下就换行。
private struct Wrapping: Layout {
    let spacing: CGFloat, lineSpacing: CGFloat
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        frames(subviews, width: proposal.width ?? .infinity).reduce(.zero) { CGSize(width: max($0.width, $1.maxX), height: max($0.height, $1.maxY)) }
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (view, frame) in zip(subviews, frames(subviews, width: bounds.width)) {
            view.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY), proposal: ProposedViewSize(frame.size))
        }
    }
    private func frames(_ subviews: Subviews, width: CGFloat) -> [CGRect] {
        var next = CGPoint.zero, line: CGFloat = 0
        return subviews.map { view in
            let size = view.sizeThatFits(.unspecified)
            if next.x > 0, next.x + size.width > width { next = CGPoint(x: 0, y: next.y + line + lineSpacing); line = 0 }
            defer { next.x += size.width + spacing; line = max(line, size.height) }
            return CGRect(origin: next, size: size)
        }
    }
}

/// 用 AppKit 的：系统没开「键盘导航」时 Tab 也要到得了，空格勾选。
private struct CheckBox: NSViewRepresentable {
    let title: String, spoken: String, isOn: Bool
    let toggle: () -> Void
    func makeNSView(context: Context) -> Button { Button() }
    func updateNSView(_ view: Button, context: Context) {
        view.flip = toggle
        view.isOn = isOn
        view.attributedTitle = NSAttributedString(string: title, attributes: [.font: NSFont.systemFont(ofSize: 13), .foregroundColor: isOn ? NSColor.labelColor : NSColor(Color.quiet)])   // 按钮存着画好的标题，要换成新的颜色对象才重画；`Color.quiet` 随主题换对象
        view.setAccessibilityLabel(spoken); view.cell?.setAccessibilityLabel(spoken)   // 旁白读的是 cell
    }
    final class Button: NSButton {
        var flip: () -> Void = {}
        /// 真实状态。点了之后可能还要问，没答应的话不能停在勾上的样子。
        var isOn = false { didSet { state = isOn ? .on : .off } }
        private let ring = FocusRing()
        init() {
            super.init(frame: .zero)
            setButtonType(.switch)
            target = self; action = #selector(toggle)
        }
        @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
        override var acceptsFirstResponder: Bool { true }
        override var canBecomeKeyView: Bool { window != nil && !isHiddenOrHasHiddenAncestor }
        override func becomeFirstResponder() -> Bool { ring.move(to: self); return super.becomeFirstResponder() }
        override func resignFirstResponder() -> Bool { ring.move(to: nil); return super.resignFirstResponder() }
        @objc private func toggle() { flip(); state = isOn ? .on : .off }
    }
}
