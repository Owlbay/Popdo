import AppKit
import Contracts

/// 一扇放缩略图的浮窗，各样式共用的部分：显示与藏起、指针在不在上面、拖出时让开、键盘。
/// 样式继承它，收到新的现状先叫 `take`，再决定显示什么、摆在哪里。
@MainActor class ShelfFloat {
    private(set) weak var shelf: ShelfComponent?
    let hands: ShelfHands
    let rack: ShelfRack
    private(set) var panel = ShelfPanel()
    /// 垫在后面的一扇，不接鼠标，跟着一起显示、藏起、变淡。摆在哪里由样式定。
    let underlay: ShelfPanel?
    private(set) var scene: ShelfScene?
    private(set) var isShown = false
    /// 键盘在架子上。
    private(set) var isDriven = false
    /// 正在拖出，整扇窗变淡、不接鼠标。
    private(set) var isAside = false
    private var isPointed = false, restoring: Subscription?
    /// 键盘选中的那张。放下键盘后留着，下次从它开始。
    private(set) var selected: ShelfItem.ID?

    init(_ shelf: ShelfComponent, rack: ShelfRack, underlay: ShelfPanel? = nil) {
        self.shelf = shelf; self.rack = rack; self.underlay = underlay; hands = shelf.environment.hands
        rack.onPointer = { [weak self] in self?.notePointer(mayBeInside: $0) }
        wire()
    }
    private func wire() {
        panel.onKey = { [weak self] in self?.press($0) ?? false }
        panel.onBlur = { [weak self] in self?.letGo() }
        panel.onPress = { [weak self] in if let self, let scene, scene.ceiling != nil, isShown { hands.show(panel, scene.ceiling) } }   // 点击会把窗口提到最前，立即回到询问窗后面
    }

    // MARK: 显示

    /// 换成新的现状。选中的那张没了，换成相邻的。
    func take(_ scene: ShelfScene) {
        guard let shelf else { return }
        if let selected, !scene.items.contains(where: { $0.id == selected }) {
            let index = self.scene?.items.firstIndex { $0.id == selected } ?? 0
            self.selected = scene.items.isEmpty ? nil : scene.items[min(index, scene.items.count - 1)].id
        }
        let isRaised = scene.ceiling != self.scene?.ceiling
        self.scene = scene
        rack.set(scene.items) { item in
            let card = ShelfCard(item, on: shelf)
            card.onLift = { [weak self] in self?.stepAside() }
            card.onDrop = { [weak self] in self?.comeBack() }
            card.onMenuClosed = { [weak self] in self?.notePointer(mayBeInside: true) }
            return card
        }
        if isDriven {
            if scene.isExpanded, scene.isVisible, !scene.items.isEmpty { mark() } else { giveBackKeys() }
        }
        if isRaised, isShown { isShown = false }   // 重新排一次前后
    }
    func show(_ content: NSView, at frame: CGRect) {
        if panel.contentView !== content { panel.contentView = content }
        panel.setFrame(frame, display: false)
        content.layoutSubtreeIfNeeded()
        rack.settle()
        panel.invalidateShadow()
        raise()
        notePointer(mayBeInside: true)
    }
    private func raise() {
        guard !isShown, let scene else { return }
        isShown = true
        for window in [underlay, panel].compactMap(\.self) {   // 后显示的在前面
            window.level = scene.ceiling == nil ? .floating : .normal   // 询问窗在普通层级，只降层级不够，还要排在它后面
            hands.show(window, scene.ceiling)
        }
    }
    private func lower() {
        guard isShown else { return }
        isShown = false
        hands.hide(panel)
        if let underlay { hands.hide(underlay) }
    }
    func hide() {
        if isDriven { letGo() }
        lower()
        notePointer(mayBeInside: false)
    }
    func close() {
        restoring = nil
        hide()
        retire(panel)
        if let underlay { retire(underlay) }
    }
    private func retire(_ panel: ShelfPanel) {
        panel.onBlur = {}; panel.onKey = { _ in false }; panel.onPress = {}
        panel.contentView = nil
        panel.close()
    }
    /// 那张图此刻在屏幕上的位置；收起着就是整扇窗。
    func spot(of item: ShelfItem) -> CGRect? {
        guard isShown, let scene else { return nil }
        guard scene.isExpanded, let card = rack.card(of: item.id) else { return panel.frame }
        let shown = panel.convertToScreen(card.convert(card.bounds, to: nil)).intersection(panel.frame)
        return shown.isEmpty ? panel.frame : shown
    }

    // MARK: 指针

    /// 只在变了时报告；收起时组件那边已经全部清掉。
    func notePointer(mayBeInside: Bool) {
        guard let shelf else { return }
        let point = shelf.environment.pointer(), isInside = isShown && !isAside && scene?.isExpanded == true && (mayBeInside && panel.frame.contains(point) || isNear(point))
        rack.hover(at: isInside ? panel.convertPoint(fromScreen: point) : nil)
        if isInside != isPointed { isPointed = isInside; shelf.use(.pointer, isInside) }
    }

    /// 不在这扇窗上、也算在架子上的地方。
    func isNear(_ point: CGPoint) -> Bool { false }

    // MARK: 拖出

    /// 让被架子压着的地方也能当落点。
    private func stepAside() {
        restoring = nil
        isAside = true
        shelf?.use(.drag, true)
        panel.alphaValue = 0.3; underlay?.alphaValue = 0.3
        panel.ignoresMouseEvents = true
        notePointer(mayBeInside: false)
    }
    private func comeBack() {
        restoring = shelf?.environment.after(.milliseconds(300)) { [weak self] in self?.restore() }
    }
    /// 换一扇新窗：动过 `ignoresMouseEvents` 的那扇，透明处再也不放鼠标过去。
    private func restore() {
        restoring = nil
        isAside = false
        let old = panel, content = old.contentView
        if isDriven { letGo() }
        panel = ShelfPanel()
        wire()
        panel.setFrame(old.frame, display: false)
        old.contentView = nil
        panel.contentView = content
        if isShown { isShown = false; raise() }
        underlay?.alphaValue = 1
        hands.hide(old)
        retire(old)
        shelf?.use(.drag, false)
        notePointer(mayBeInside: true)
    }

    // MARK: 键盘

    /// 接过键盘，选中上次那张，没有就是最新的。
    func focus() {
        guard let scene, scene.isExpanded, scene.isVisible, isShown else { return }
        isDriven = true
        panel.takesKeys = true
        hands.takeKey(panel)
        if scene.ceiling != nil { hands.show(panel, scene.ceiling) }
        shelf?.use(.keyboard, true)
        if rack.card(of: selected) == nil { selected = scene.items.first?.id }
        mark()
    }
    private func mark() {
        for card in rack.cards { card.isSelected = isDriven && card.item.id == selected }
        guard isDriven, let card = rack.card(of: selected) else { return }
        panel.makeFirstResponder(card)   // 旁白跟着走
        rack.reveal(card)
    }
    /// 键盘已经不在这里了。
    private func letGo() {
        guard isDriven else { return }
        isDriven = false
        panel.takesKeys = false
        mark()
        shelf?.use(.keyboard, false)
    }
    /// 把键盘还给原应用。系统没有「放弃键盘」的调用，收起再显示即可（同贴图）。
    private func giveBackKeys() {
        letGo()
        lower()
    }
    /// 哪个键往看到的次序的前面走，哪个往后。
    var steps: (back: ShelfKey, forward: ShelfKey) { (.up, .down) }
    private func press(_ key: ShelfKey) -> Bool {
        guard isDriven, let shelf, let card = rack.card(of: selected) else { return false }
        switch key {
        case steps.back, steps.forward:
            let cards = rack.cards, index = cards.firstIndex(of: card)! + (key == steps.back ? -1 : 1)
            if cards.indices.contains(index) { selected = cards[index].item.id; mark() }
        case .up, .down, .left, .right: return false
        case .copy: shelf.acts.copy(card.item)
        case .save: shelf.acts.save(card.item)
        case .remove: shelf.remove(card.item)
        case .menu: card.openMenu()
        case .leave: giveBackKeys(); raise()
        }
        return true
    }
}
