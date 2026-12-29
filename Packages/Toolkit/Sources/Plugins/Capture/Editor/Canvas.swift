import Contracts
import CoreGraphics
import Foundation
import Words

/// 一张画布的全部状态：文档、撤销重做、当前工具与选中项，以及界面要显示的提示。不认识窗口与事件。
@MainActor @Observable final class Canvas {
    struct Notice: Equatable { var text: String, isFailure = false }

    let title: String
    /// 另存时建议的名称。
    let fileName: String
    /// 从选区打开时的屏幕位置；文件与剪贴板图片没有。
    let target: ScreenTarget?
    let source = ContentSource()
    /// 样式里的一个单位等于多少图像像素。大图缩着看，线要按比例加粗才看得清。
    let unit: CGFloat
    let styles: StyleBook
    @ObservationIgnored let backdrop: Backdrop
    private let owner: Owner

    private(set) var document = Document() { didSet { updateGhost() } }
    private var undoStack: [Document] = []
    private var redoStack: [Document] = []
    private var saved = Document()
    /// 正在合并成一步的修改开始之前的样子：拖动滑块、输入一段文字都只算一次撤销。
    private var group: Document?

    private(set) var tool = Tool.pen { didSet { updateGhost() } }
    private(set) var selection: Mark.ID?
    /// 正在输入的文字对象。内容随输入实时写进文档，因此停用、退出时不会漏掉它。
    private(set) var typing: Mark?
    /// 裁剪中的范围，确认后才写进文档。
    private(set) var cropping: CGRect?
    /// 正在裁剪：导出类操作此时停用，画面还没定下来。
    var isCropping: Bool { cropping != nil }
    /// 拖动中的对象，松开才写进文档。
    @ObservationIgnored private(set) var draft: Mark?

    /// 「显示水印」没有被关掉。没有文字时文档里存不下水印，所以另记。
    private var wantsWatermark = true

    // 只供界面显示，由窗口控制器维护。
    var notice: Notice?
    var isCopying = false
    /// 正在交接时的说明。与复制分开记：两件事可以同时进行，先完的不能抹掉另一件的进度。
    var delivering: String?
    var busy: String? { filtering != nil ? tr("正在处理选区…") : delivering ?? (isCopying ? tr("正在复制…") : nil) }
    var zoom: CGFloat = 1
    var offers: [ActionDescriptor] = []
    var liveOffers: [ActionDescriptor] = []

    /// 接到画布视图。
    @ObservationIgnored var redraw: (CGRect) -> Void = { _ in }
    @ObservationIgnored var relayout: () -> Void = {}
    @ObservationIgnored var endTyping: () -> Void = {}
    @ObservationIgnored var restyleTyping: () -> Void = {}
    @ObservationIgnored var updateGhost: () -> Void = {}
    /// 键盘交还画布。
    @ObservationIgnored var takeFocus: () -> Void = {}
    /// 接到水印的文字框：组到一半的字按原样上屏，不丢。
    @ObservationIgnored var endLabel: () -> Void = {}
    @ObservationIgnored var addToPhotos: () -> Void = {}

    init(title: String, fileName: String, backdrop: Backdrop, tool: Tool, target: ScreenTarget?, styles: StyleBook, owner: Owner) {
        self.title = title; self.fileName = fileName; self.backdrop = backdrop; self.target = target; self.styles = styles; self.owner = owner
        let scale = backdrop.base.scale, long = max(backdrop.size.width, backdrop.size.height), short = min(backdrop.size.width, backdrop.size.height)
        // 比 16:9 更长的图（滚动长图）不会整张缩着看，多出来的长度不算，否则最细的笔也会盖掉一行字。
        unit = scale * max(1, min(long, short * 16 / 9) / scale / 2000)
        select(tool)
    }

    var full: CGRect { CGRect(origin: .zero, size: backdrop.size) }
    /// 画布上显示的范围。裁剪时展开整张图，才能往外放。
    var area: CGRect { cropping == nil ? document.crop ?? full : full }
    /// 界面上看到的文档：加上拖动中的对象。
    var shown: Document {
        guard let draft else { return document }
        var shown = document
        if draft.tool == .spotlight { shown.marks.removeAll { $0.tool == .spotlight } }
        if shown[draft.id] == nil { shown.marks.append(draft) } else { shown.replace(draft) }
        return shown
    }
    var selected: Mark? { selection.flatMap { id in draft?.id == id ? draft : document[id] } }
    private var pendingCrop: CGRect? { cropping.map(\.integral).flatMap { $0 == document.crop ?? full ? nil : $0 } }
    var isDirty: Bool { document != saved || pendingCrop != nil }
    var canUndo: Bool { !undoStack.isEmpty || group.map { $0 != document } == true || cropping != nil }
    var canRedo: Bool { !redoStack.isEmpty && cropping == nil }

    // MARK: 修改
    func change(_ body: (inout Document) -> Void) {
        var new = document
        body(&new)
        guard new != document else { return }
        if group == nil { undoStack.append(document) }
        redoStack = []
        apply(new)
    }
    /// 任何修改（含撤销、重做）都让旧版本作废，跟随它的识别与译文随即失效（EDT-06）。
    private func apply(_ new: Document) {
        let old = document
        document = new
        source.advance()
        notice = nil
        if let selection, new[selection] == nil { self.selection = nil }
        if old.crop != new.crop { relayout() }
        else if old.watermark != new.watermark || old.patches != new.patches || new.changes(from: old).contains(where: { $0.tool == .spotlight }) { redraw(area) }   // 铺满全图，圈不出更小的范围
        else { new.changes(from: old).forEach { redraw($0.bounds) } }
        refreshPixelations()
    }
    /// 到 `endGroup` 为止的修改合成一步。已在合并中时不重复开始。
    func beginGroup() { if group == nil { group = document } }
    func endGroup() {
        if let group, group != document { undoStack.append(group) }
        group = nil
    }
    func undo() {
        if cropping != nil { return cancelCrop() }
        settle()
        guard let last = undoStack.popLast() else { return }
        redoStack.append(document)
        apply(last)
    }
    func redo() {
        settle()
        guard let next = redoStack.popLast() else { return }
        undoStack.append(document)
        apply(next)
    }
    /// 把进行中的输入与裁剪写进文档。复制、保存、换工具之前调用，交出去的就是眼前看到的。
    func settle() {
        finishInput()
        applyCrop()
    }
    /// 只结束输入与合并中的修改，还没确认的裁剪框留着。
    func finishInput() {
        endTyping()
        endLabel()
        endGroup()
    }
    func markSaved(_ document: Document) { saved = document }

    // MARK: 工具与样式
    func select(_ tool: Tool) {
        if tool == self.tool, cropping != nil || tool != .crop { return }
        settle()
        select(nil as Mark.ID?)
        self.tool = tool
        if tool == .crop { cropping = document.crop ?? full; relayout() }
        if tool == .watermark, document.watermark == nil, wantsWatermark { isWatermarkOn = true }
        refreshPixelations()
    }
    func select(_ id: Mark.ID?) {
        guard id != selection else { return }
        let old = selected
        selection = id
        [old, selected].compactMap(\.self).forEach { redraw($0.bounds) }
        if id != nil, tool != .select { tool = .select }
    }
    /// 样式栏作用于谁：正在输入或选中的对象，否则是当前工具接下来要画的。
    private var styled: Mark? { typing ?? selected }
    var styledTool: Tool { styled?.tool ?? tool }
    var isStylingMark: Bool { styled != nil }
    var style: Style {
        get {
            guard let mark = styled else { return styles[tool] }
            var style = styles[mark.tool]
            style.ink = mark.ink
            if mark.usesSize { style.size = mark.size / unit }
            if let block = mark.block { style.block = CGFloat(block) / unit }
            return style
        }
        set {
            let old = style
            if styled == nil || tool == styled?.tool {
                var next = newValue
                // 拖把手拉出来的大小只属于那一个对象，改它的颜色时不带给接下来要画的。
                if newValue.size == old.size, tier == nil { next.size = styles[styledTool].size }
                styles[styledTool] = next
            }
            if var mark = styled, newValue != old {
                mark.ink = newValue.ink
                if mark.usesSize { mark.size = newValue.size * unit }
                switch mark.shape {
                case .mosaicBox(let rect, _): mark.shape = .mosaicBox(rect, block: pixels(newValue.block))
                case .mosaicBrush(let points, _): mark.shape = .mosaicBrush(points, block: pixels(newValue.block))
                default: break
                }
                if typing != nil { typing = mark }
                change { $0.replace(mark) }
                if typing != nil { restyleTyping() }
            }
            refreshPixelations()
            updateGhost()
        }
    }
    /// 样式栏给出的三档。空即没有尺寸可调：遮挡，以及框选的马赛克。
    var tiers: [Style.Tier] {
        if styledTool == .mosaic, !isBrushing { return [] }
        return Style.tiers(styledTool)
    }
    /// 现在是第几档；nil 即不在档上（用把手拉过），哪一档都不高亮。
    var tier: Int? {
        get { let size = style.size; return tiers.firstIndex { abs($0.size - size) < 0.01 } }
        set { if let newValue { style.size = tiers[newValue].size } }
    }
    /// 样式条上的水印，以单位计：图上有就是它，没有就是上次用的。打字与拖滑杆由界面合成一步，其余一改就是一步。
    var watermark: Watermark {
        get { document.watermark.map { $0.scaled(by: 1 / unit).checked } ?? styles.watermark }
        set {
            let old = watermark, isOn = isWatermarkOn
            var next = newValue
            if next.text == old.text, next.opacity == old.opacity {
                finishInput()
                next.text = watermark.text   // 组到一半的字刚上屏
            }
            styles.watermark = next
            wantsWatermark = isOn
            if isOn { change { $0.watermark = next.scaled(by: unit) } }
        }
    }
    /// 这张图上显不显示。只管这张图，文字和样式仍记着。
    var isWatermarkOn: Bool {
        get { document.watermark != nil || wantsWatermark && styles.watermark.isBlank }
        set {
            finishInput()
            let current = watermark
            styles.watermark = current
            wantsWatermark = newValue
            change { $0.watermark = newValue ? current.scaled(by: unit) : nil }
        }
    }
    private var isBrushing: Bool {
        if case .mosaicBrush = styled?.shape { return true }
        return tool == .mosaic && styles[.mosaic].isBrush
    }
    private func pixels(_ block: CGFloat) -> Int { max(2, Int((block * unit).rounded())) }

    // MARK: 画
    /// 按当前工具与样式新建对象。`points` 至少两个，头尾就是按下与当前的位置。
    func make(_ points: [CGPoint]) -> Mark? {
        let style = styles[tool], first = points[0], last = points[points.count - 1], rect = CGRect(from: first, to: last)
        let shape: Mark.Shape? = switch tool {
        case .pen: .pen(points)
        case .highlight: .highlight(points)
        case .mosaic: style.isBrush ? .mosaicBrush(points, block: pixels(style.block)) : .mosaicBox(rect, block: pixels(style.block))
        case .redact: .redaction(rect)
        case .measure: .measure(first, last, scale: backdrop.base.scale)
        case .spotlight: .spotlight(rect)
        case .blur, .cutout: .rectangle(rect)
        case .line: .line(first, last)
        case .arrow: .arrow(first, last)
        case .rectangle: .rectangle(rect)
        case .ellipse: .ellipse(rect)
        case .number: .number(document.nextNumber, at: last)
        case .select, .text, .watermark, .crop, .erase, .removeWatermark: nil
        }
        return shape.map { Mark(shape: $0, ink: style.ink, size: style.size * unit) }
    }
    /// - Parameter dirty: 只有这一块变了；不给就按对象新旧范围重画。
    func preview(_ mark: Mark?, dirty: CGRect? = nil) {
        let old = draft, mark = mark?.visible(within: area)
        draft = mark
        if old?.tool == .spotlight || mark?.tool == .spotlight { redraw(area) }
        else if let dirty { redraw(dirty) } else { [old, mark, selected].compactMap(\.self).forEach { redraw($0.bounds) } }
    }
    /// 松开鼠标：拖动中的对象写进文档，算一步。
    func commitDraft() {
        guard let mark = draft else { return }
        draft = nil
        redraw(mark.bounds)
        let isNew = document[mark.id] == nil
        if isNew, tool.isFilter { return filter(mark.frame) }
        change { doc in
            if mark.tool == .spotlight { doc.marks.removeAll { $0.tool == .spotlight } }
            if isNew || mark.tool == .spotlight { doc.marks.append(mark) } else { doc.replace(mark) }
        }
        // 画完仍选中、工具不变：接着改颜色、粗细就是改它，也能直接拖把手。
        if isNew { selection = mark.id }
    }
    /// 改用遮挡：选中的马赛克原地换成盖住同一范围的遮挡，算一步；没选中时只换工具。
    func switchToRedaction() {
        settle()
        let mark = selected
        select(.redact)
        guard let mark, mark.layer == .mosaic else { return }
        change { $0.replace(Mark(id: mark.id, shape: .redaction(mark.cover.intersection(full)), ink: styles[.redact].ink, size: unit).visible(within: full)) }
        selection = mark.id
    }
    func deleteSelection() {
        guard let selection else { return }
        change { $0.marks.removeAll { $0.id == selection } }
    }
    func nudge(_ offset: CGVector) {
        if let mark = selected { change { $0.replace(mark.moved(by: offset, keepingWithin: area, margin: reach)) } }
    }
    /// 对象至少留这么多在画面里。
    var reach: CGFloat { 8 * unit }
    /// 最上面的那个。
    func mark(at point: CGPoint, tolerance: CGFloat) -> Mark? {
        for layer in Mark.Layer.allCases.reversed() {
            if let hit = document.marks.last(where: { $0.layer == layer && $0.contains(point, tolerance: tolerance) }) { return hit }
        }
        return nil
    }

    // MARK: 文字
    func newText(at point: CGPoint) -> Mark {
        let style = styles[.text], size = style.size * unit
        return Mark(shape: .text(TextBlock(origin: point, wrap: max(size * 2, area.maxX - point.x))), ink: style.ink, size: size)
    }
    func startTyping(_ mark: Mark) {
        beginGroup()
        typing = mark
        redraw(mark.bounds)
    }
    /// 输入框每变一次调用一次。清空即删掉对象，重新输入时放回原来的层次。
    func type(_ string: String) {
        guard var mark = typing, case .text(var block) = mark.shape, block.string != string else { return }
        block.string = string
        mark.shape = .text(block)
        typing = mark
        let before = group ?? document, isBlank = string.allSatisfy(\.isWhitespace)
        change { document in
            document.marks = before.marks
            if isBlank { document.marks.removeAll { $0.id == mark.id } }
            else if document[mark.id] == nil { document.marks.append(mark) } else { document.replace(mark) }
        }
    }
    func finishTyping() {
        guard let mark = typing else { return }
        typing = nil
        endGroup()
        if document[mark.id] != nil { selection = mark.id }
        redraw(mark.bounds)
    }

    // MARK: 裁剪
    func previewCrop(_ rect: CGRect) {
        guard cropping != nil else { return }
        cropping = rect.intersection(full)
        redraw(full)
    }
    /// 眼前看到的文档：裁剪框还没确认，也按它算。只算出来，不改画布。
    var cropped: Document {
        guard let area = cropping?.integral.intersection(full), !area.isEmpty else { return document }
        var cropped = document
        cropped.crop = area == full ? nil : area
        return cropped
    }
    func applyCrop() {
        guard cropping != nil else { return }
        let cropped = cropped
        leaveCrop()
        change { $0 = cropped }
    }
    func cancelCrop() { if cropping != nil { leaveCrop() } }
    private func leaveCrop() {
        cropping = nil
        tool = .select
        relayout()
        refreshPixelations()
    }

    // MARK: 马赛克小图
    @ObservationIgnored private var pixelations: [Int: (key: Pixelation, image: ImageRef)] = [:]
    @ObservationIgnored private var worker: Task<Void, Never>?
    private var isClosed = false

    private var wantedPixelations: [Pixelation] {
        var document = document
        document.crop = cropping == nil ? document.crop : nil
        var wanted = Pixelation.needed(for: document, size: backdrop.size)
        // 选中马赛克工具时就先算好，拖出第一笔即可看到效果。
        let next = pixels(styles[.mosaic].block)
        if tool == .mosaic, !wanted.contains(where: { $0.block == next }) { wanted.append(Pixelation(block: next, visible: document.crop ?? full, hidden: [])) }
        return wanted
    }
    /// 在后台补齐缺的小图。每算完一张都按最新状态重看还缺哪张，拖动滑块经过的中间值因此自然跳过。
    private func refreshPixelations() {
        guard worker == nil, !isClosed, wantedPixelations.contains(where: { pixelations[$0.block]?.key != $0 }) else { return }
        worker = Task { [owner, base = backdrop.base] in
            while !Task.isCancelled, let next = wantedPixelations.first(where: { pixelations[$0.block]?.key != $0 }) {
                do throws(ActionError) {
                    let image = try await owner.run(tr("生成马赛克"), work: { try next.render(base, owner: owner) }, commit: { $0 })
                    pixelations[next.block]?.image.release()
                    pixelations[next.block] = (next, image)
                } catch {
                    if case .failed(_, let text) = error { notice = Notice(text: text, isFailure: true) }
                    break
                }
                let blocks = Set(wantedPixelations.map(\.block)).union([next.block])
                for (block, entry) in pixelations where !blocks.contains(block) { entry.image.release(); pixelations[block] = nil }
                shown.marks.filter { $0.layer == .mosaic }.forEach { redraw($0.bounds) }
            }
            worker = nil
        }
    }
    /// 预览用：没有正好的就给格子大小最接近的一张。
    func pixelated(_ block: Int) -> (image: CGImage, block: CGFloat)? {
        guard let nearest = pixelations.keys.min(by: { abs($0 - block) < abs($1 - block) }), let image = try? pixelations[nearest]?.image.cgImage() else { return nil }
        return (image, CGFloat(nearest))
    }
    /// 预览里的马赛克是否已是最终效果。
    var isPixelationCurrent: Bool { worker == nil && wantedPixelations.allSatisfy { pixelations[$0.block]?.key == $0 } }

    private(set) var filtering: Task<Void, Never>?
    func filter(_ rect: CGRect) {
        let rect = rect.integral.intersection(area)
        guard !rect.isEmpty, tool.isFilter, filtering == nil else { return }
        settle()
        notice = nil
        let version = source.current
        filtering = Task { [owner, tool, base = backdrop.base, document] in
            defer { filtering = nil }
            do throws(ActionError) {
                try await owner.run(tool.title, following: version, work: {
                    try ImagePatch.make(tool, in: rect, document: document, base: base, owner: owner)
                }) { patch in
                    change { $0.patches.append(patch) }
                }
            } catch {
                if case .failed(_, let reason) = error { notice = Notice(text: reason, isFailure: true) }
            }
        }
    }

    // MARK: 结束
    /// 释放底图、缩小图与撤销记录，之前发出的版本全部作废。可重复调用。
    func close() {
        isClosed = true
        worker?.cancel()
        filtering?.cancel()
        source.close()
        for entry in pixelations.values { entry.image.release() }
        pixelations = [:]
        undoStack = []; redoStack = []; group = nil; draft = nil; typing = nil
        document.patches = []; saved.patches = []
        backdrop.release()
    }
    func finishWork() async { await worker?.value; await filtering?.value }
}
