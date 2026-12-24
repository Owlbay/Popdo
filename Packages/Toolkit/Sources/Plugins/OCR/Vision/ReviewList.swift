import AppKit
import Look

/// 识别出的行，一行一格。上下键与 Tab 在行间走，空格勾选，回车进出编辑。
final class LineTable: NSTableView, NSTableViewDataSource, NSTableViewDelegate, NSTextFieldDelegate {
    static let rowSize: CGFloat = 38, gap: CGFloat = 4
    private let model: ReviewModel
    private var batch = -1
    /// 正在改的那一行，与改之前的字。
    private(set) var editing: (id: Int, before: String)?
    /// 走到头了，焦点交给别的控件。
    var onLeave: (_ isForward: Bool) -> Void = { _ in }

    init(_ model: ReviewModel) {
        self.model = model
        super.init(frame: .zero)
        let column = NSTableColumn(identifier: .init("line"))
        column.resizingMask = .autoresizingMask
        addTableColumn(column)
        columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        headerView = nil
        style = .plain
        rowHeight = Self.rowSize
        intercellSpacing = NSSize(width: 0, height: Self.gap)
        backgroundColor = .clear
        selectionHighlightStyle = .none
        allowsTypeSelect = false
        allowsMultipleSelection = false
        focusRingType = .none
        dataSource = self; delegate = self
        setAccessibilityLabel(Wording.list)
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    /// 照模型重画。换了一份结果才重建各行，否则正在打的字和焦点会丢。
    func update() {
        if batch != model.batch {
            batch = model.batch
            editing = nil
            reloadData()
        }
        if let focused = model.focused, let index = model.rows.firstIndex(where: { $0.id == focused }) {
            if selectedRow != index { selectRowIndexes([index], byExtendingSelection: false); scrollRowToVisible(index) }
        } else if selectedRow >= 0 { deselectAll(nil) }
        enumerateAvailableRowViews { view, index in
            if let cell = view.view(atColumn: 0) as? LineCell, model.rows.indices.contains(index) { refresh(cell, index) }
        }
    }
    private func refresh(_ cell: LineCell, _ index: Int) {
        let row = model.rows[index], isEditing = editing?.id == row.id
        cell.show(row, isEditing: isEditing, isFocused: !isEditing && index == selectedRow && window?.firstResponder === self)
    }

    func numberOfRows(in tableView: NSTableView) -> Int { model.rows.count }
    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let cell = makeView(withIdentifier: LineCell.name, owner: nil) as? LineCell ?? LineCell()
        cell.onToggle = { [model] in model.focused = $0; model.toggle($0) }
        cell.field.delegate = self
        cell.field.onFocus = { [weak self, weak cell] in if let cell { self?.began(cell.id, cell.field.currentEditor()?.undoManager) } }
        // 图一改行就清空，表格要等下一轮才知道，这之前还会照旧行数来要格子。
        if model.rows.indices.contains(row) { refresh(cell, row) }
        return cell
    }
    func tableViewSelectionDidChange(_ notification: Notification) {
        model.focused = model.rows.indices.contains(selectedRow) ? model.rows[selectedRow].id : nil
    }
    /// 点一下字就能改，不用先选中再点第二下。
    override func validateProposedFirstResponder(_ responder: NSResponder, for event: NSEvent?) -> Bool { true }
    override func becomeFirstResponder() -> Bool {
        if selectedRow < 0, !model.rows.isEmpty { selectRowIndexes([0], byExtendingSelection: false) }
        return super.becomeFirstResponder()
    }

    // MARK: 键盘

    override func keyDown(with event: NSEvent) {
        let isPlain = event.modifierFlags.isDisjoint(with: [.command, .option, .control])
        switch event.keyCode {
        case 49 where isPlain: if !event.isARepeat, let focused = model.focused { model.toggle(focused) }
        case 36 where isPlain, 76 where isPlain: beginEditing()
        case 48 where isPlain: step(event.modifierFlags.contains(.shift) ? -1 : 1)
        default: super.keyDown(with: event)
        }
    }
    override func selectAll(_ sender: Any?) { model.setAll(true) }
    /// 只许选中一行时，系统把主菜单的「全选」停掉；这里的全选是勾选，与选中几行无关。
    override func validateUserInterfaceItem(_ item: any NSValidatedUserInterfaceItem) -> Bool {
        item.action == #selector(selectAll(_:)) ? !model.rows.isEmpty : super.validateUserInterfaceItem(item)
    }
    private func step(_ by: Int) {
        let next = selectedRow + by
        guard model.rows.indices.contains(next) else { return onLeave(by > 0) }
        selectRowIndexes([next], byExtendingSelection: false)
        scrollRowToVisible(next)
    }
    func beginEditing() {
        guard selectedRow >= 0, let cell = view(atColumn: 0, row: selectedRow, makeIfNecessary: true) as? LineCell else { return }
        window?.makeFirstResponder(cell.field)
        cell.field.currentEditor()?.selectedRange = NSRange(location: cell.field.stringValue.utf16.count, length: 0)
    }
    private func began(_ id: Int, _ undo: UndoManager?) {
        // 撤销与重做不发文字变动的通知；不跟上，复制出去的就不是看到的字。每次编辑的撤销记录都是新的一份。
        for name in [Notification.Name.NSUndoManagerDidUndoChange, .NSUndoManagerDidRedoChange] {
            NotificationCenter.default.removeObserver(self, name: name, object: nil)
            if let undo { NotificationCenter.default.addObserver(self, selector: #selector(undone), name: name, object: undo) }
        }
        guard editing?.id != id, let row = model.rows.first(where: { $0.id == id }) else { return }
        editing = (id, row.text)
        model.focused = id
        update()
    }
    @objc private func undone() {
        if batch == model.batch, let editing, let editor = window?.firstResponder as? NSTextView { model.setText(editor.string, of: editing.id) }
    }
    func controlTextDidChange(_ notification: Notification) {
        if let field = notification.object as? NSTextField, let id = (field.superview as? LineCell)?.id { model.setText(field.stringValue, of: id) }
    }
    func controlTextDidEndEditing(_ notification: Notification) {
        guard let id = ((notification.object as? NSView)?.superview as? LineCell)?.id, editing?.id == id else { return }
        editing = nil
        update()
    }
    func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
        switch command {
        case #selector(insertNewline): window?.makeFirstResponder(self)
        case #selector(cancelOperation):
            if let editing { model.setText(editing.before, of: editing.id) }
            window?.makeFirstResponder(self)
        case #selector(insertTab), #selector(moveDown): window?.makeFirstResponder(self); step(1)
        case #selector(insertBacktab), #selector(moveUp): window?.makeFirstResponder(self); step(-1)
        default: return false
        }
        return true
    }
}

/// 一行：勾选框、可以改的等宽文字、拿不准时行尾的警告。
final class LineCell: NSView {
    static let name = NSUserInterfaceItemIdentifier("line")
    let field = LineField(), box = NSButton(checkboxWithTitle: "", target: nil, action: nil)
    private let mark = NSImageView(image: NSImage(systemSymbolName: "exclamationmark.triangle", accessibilityDescription: nil)!.withSymbolConfiguration(.init(pointSize: 13, weight: .regular))!)
    private(set) var id = -1
    var onToggle: (Int) -> Void = { _ in }
    private var look = (isOn: false, isEditing: false, isFocused: false) { didSet { if look != oldValue { needsDisplay = true } } }

    init() {
        super.init(frame: .zero)
        identifier = Self.name
        box.imagePosition = .imageOnly
        box.target = self; box.action = #selector(tapped)
        mark.contentTintColor = .warning
        mark.toolTip = Wording.doubtful
        mark.setAccessibilityLabel(Wording.doubtful)
        for view in [box, field, mark] { addSubview(view) }
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }

    func show(_ row: ReviewModel.Row, isEditing: Bool, isFocused: Bool) {
        id = row.id
        box.state = row.isOn ? .on : .off
        box.cell?.setAccessibilityLabel(row.text)
        if field.stringValue != row.text { field.stringValue = row.text }
        field.toolTip = row.text
        mark.isHidden = !row.isDoubtful
        look = (row.isOn, isEditing, isFocused)
    }
    override func layout() {
        super.layout()
        let middle = bounds.midY, right = mark.isHidden ? bounds.maxX - 10 : bounds.maxX - 36
        box.frame = CGRect(x: 9, y: middle - 9, width: 18, height: 18)
        let height = ceil(field.intrinsicContentSize.height)
        field.frame = CGRect(x: 35, y: (middle - height / 2).rounded(), width: max(0, right - 35), height: height)
        mark.frame = CGRect(x: bounds.maxX - 26, y: middle - 8, width: 16, height: 16)
    }
    /// 编辑框与焦点框画在格子边上，留一点就不会被裁掉。
    override func draw(_ dirtyRect: NSRect) {
        let shape = NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: 8, yRadius: 8)
        if look.isEditing { NSColor.windowBackgroundColor.setFill(); shape.fill() } else if look.isOn { NSColor.reviewCard.setFill(); shape.fill() }
        guard look.isEditing || look.isFocused else { return }
        shape.lineWidth = 2
        (look.isEditing ? NSColor.controlAccentColor : .keyboardFocusIndicatorColor).setStroke()
        shape.stroke()
    }
    @objc private func tapped() { onToggle(id) }
}
final class LineField: NSTextField {
    var onFocus: () -> Void = {}
    init() {
        super.init(frame: .zero)
        isBordered = false
        drawsBackground = false
        focusRingType = .none
        font = .monospacedSystemFont(ofSize: 13, weight: .regular)
        cell?.usesSingleLineMode = true
        cell?.lineBreakMode = .byTruncatingTail
        cell?.isScrollable = true
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
    override func becomeFirstResponder() -> Bool {
        let isIn = super.becomeFirstResponder()
        if isIn { onFocus() }
        return isIn
    }
}
