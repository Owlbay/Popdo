import Contracts
import SwiftUI

/// 工具栏能发起的操作，由窗口控制器实现。
@MainActor protocol EditorCommands: AnyObject {
    func undo()
    func redo()
    func copyImage()
    func copyAndClose()
    func save()
    func handOff(_ action: ActionDescriptor)
    func startLive(_ action: ActionDescriptor)
    func fit()
    func zoom(to zoom: CGFloat)
    func zoomIn()
    func zoomOut()
}

/// 首层：常用工具、交接、复制；其余在「更多」里。变窄时先收起交接与撤销，复制和更多始终在（spec 第 2.4 节）。
struct ToolBar: View {
    let canvas: Canvas
    let commands: any EditorCommands
    static let height: CGFloat = 44

    var body: some View {
        ViewThatFits(in: .horizontal) {
            row(hasTitles: true, hasOffers: true, hasHistory: true)
            row(hasTitles: false, hasOffers: true, hasHistory: true)
            row(hasTitles: false, hasOffers: false, hasHistory: true)
            row(hasTitles: false, hasOffers: false, hasHistory: false)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("标注工具栏")
    }
    private func row(hasTitles: Bool, hasOffers: Bool, hasHistory: Bool) -> some View {
        let primary = canvas.offers.filter { $0.placement.tier == .primary }, more = canvas.offers.filter { $0.placement.tier == .more }
        return HStack(spacing: 4) {
            ForEach(Tool.primary, id: \.self, content: button)
            // 正在用的工具若在「更多」里，就摆出来，当前工具始终看得见。
            if Tool.more.contains(canvas.tool) { button(canvas.tool) }
            MoreMenu(canvas: canvas, commands: commands, offers: (hasOffers ? [] : primary) + more, hasHistory: !hasHistory)
            Spacer(minLength: 8)
            if hasHistory {
                BarButton("撤销", symbol: "arrow.uturn.backward", help: "撤销（⌘Z）") { commands.undo() }.disabled(!canvas.canUndo)
                BarButton("重做", symbol: "arrow.uturn.forward", help: "重做（⇧⌘Z）") { commands.redo() }.disabled(!canvas.canRedo)
                if hasOffers, !primary.isEmpty { Divider().frame(height: 20).padding(.horizontal, 4) }
            }
            if hasOffers {
                ForEach(primary) { action in
                    BarButton(action.title, symbol: action.symbol, hasTitle: hasTitles, help: action.title) { commands.handOff(action) }.disabled(canvas.delivering != nil)
                }
            }
            Button { commands.copyImage() } label: { Text("复制").padding(.horizontal, 6) }
                .buttonStyle(.borderedProminent)
                .help("复制并继续（⌘C）")
                .padding(.leading, 4)
        }
        .padding(.horizontal, 12)
        .fixedSize(horizontal: false, vertical: true)
    }
    private func button(_ tool: Tool) -> some View {
        BarButton(tool.title, symbol: tool.symbol, isOn: canvas.tool == tool, help: "\(tool.title)（\(tool.key.name)）") { canvas.select(tool) }
    }
}

private struct MoreMenu: View {
    let canvas: Canvas
    let commands: any EditorCommands
    let offers: [ActionDescriptor], hasHistory: Bool
    var body: some View {
        Menu {
            Section {
                ForEach(Tool.more, id: \.self) { tool in
                    Toggle(isOn: Binding { canvas.tool == tool } set: { _ in canvas.select(tool) }) { Label("\(tool.title)（\(tool.key.name)）", systemImage: tool.symbol) }
                }
            }
            if hasHistory {
                Section {
                    Button("撤销") { commands.undo() }.disabled(!canvas.canUndo)
                    Button("重做") { commands.redo() }.disabled(!canvas.canRedo)
                }
            }
            if !offers.isEmpty {
                Section { ForEach(offers) { action in Button { commands.handOff(action) } label: { Label(action.title, systemImage: action.symbol) } } }
                    .disabled(canvas.delivering != nil)
            }
            if !canvas.liveOffers.isEmpty {
                // 只交出屏幕位置，图上的标注带不过去（XFR-03）。
                Section("录制画面不含刚才的遮挡") {
                    ForEach(canvas.liveOffers) { action in Button { commands.startLive(action) } label: { Label(action.title, systemImage: action.symbol) } }
                }.disabled(canvas.delivering != nil)
            }
            Section {
                Button("另存为 PNG…（⌘S）") { commands.save() }
                Button("复制并关闭（⌘↩）") { commands.copyAndClose() }
            }
        } label: { Image(systemName: "ellipsis.circle").font(.system(size: 15)).frame(width: 30, height: 28) }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .help("更多").accessibilityLabel("更多")
    }
}

/// 当前工具的样式，或裁剪的确认按钮。
struct StyleBar: View {
    @Bindable var canvas: Canvas
    static let height: CGFloat = 36
    var body: some View {
        HStack(spacing: 12) {
            if let rect = canvas.cropping { crop(rect) }
            else if canvas.styledTool == .select { hint("点一下对象即可选中：拖动移动，拖把手调整大小，双击文字修改，⌫ 删除"); Spacer(minLength: 0) }
            else { style(canvas.styledTool); Spacer(minLength: 0) }
        }
        .padding(.horizontal, 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .controlSize(.small)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("样式")
    }
    private func hint(_ text: String) -> some View { Text(text).font(.callout).foregroundStyle(.secondary).lineLimit(1).help(text) }

    @ViewBuilder private func crop(_ rect: CGRect) -> some View {
        Text(verbatim: "\(Int(rect.integral.width)) × \(Int(rect.integral.height)) 像素").font(.callout).monospacedDigit()
        hint("拖出范围或拖动边框")
        Spacer(minLength: 0)
        Button("还原整张图") { canvas.previewCrop(canvas.full) }.disabled(rect == canvas.full)
        Button("取消") { canvas.cancelCrop() }
        Button("裁剪") { canvas.applyCrop() }.buttonStyle(.borderedProminent)
    }
    @ViewBuilder private func style(_ tool: Tool) -> some View {
        if canvas.isStylingMark, tool != canvas.tool { Text(tool.title).font(.callout).fontWeight(.medium) }
        if tool == .mosaic {
            if canvas.tool == .mosaic {
                Picker("方式", selection: $canvas.style.isBrush) { Text("框选").tag(false); Text("涂抹").tag(true) }
                    .pickerStyle(.segmented).labelsHidden().fixedSize()
            }
            slider("格子", $canvas.style.block, Style.blocks)
            if canvas.style.isBrush || canvas.selected.map({ if case .mosaicBrush = $0.shape { true } else { false } }) == true { size(tool) }
            hint("马赛克只弱化细节，敏感内容请用实色遮挡")
        } else {
            HStack(spacing: 5) { ForEach(Ink.allCases, id: \.self, content: swatch) }
                .accessibilityElement(children: .contain).accessibilityLabel("颜色")
            size(tool)
            if tool == .redact { hint("遮挡始终盖在最上层，复制和保存后无法还原") }
        }
    }
    @ViewBuilder private func size(_ tool: Tool) -> some View {
        if let (title, range) = Style.sizes(tool) { slider(title, $canvas.style.size, range) }
    }
    private func slider(_ title: String, _ value: Binding<CGFloat>, _ range: ClosedRange<CGFloat>) -> some View {
        HStack(spacing: 6) {
            Text(title).font(.callout).foregroundStyle(.secondary)
            // 拖动滑块从按下到松开只算一次撤销。
            Slider(value: Binding { min(max(value.wrappedValue, range.lowerBound), range.upperBound) } set: { value.wrappedValue = $0 }, in: range) { isEditing in
                if isEditing { canvas.beginGroup() } else if canvas.typing == nil { canvas.endGroup() }
            }
            .frame(width: 110).accessibilityLabel(title)
        }
    }
    private func swatch(_ ink: Ink) -> some View {
        let isOn = canvas.style.ink == ink
        return Button { canvas.style.ink = ink } label: {
            Circle().fill(Color(cgColor: ink.cgColor))
                .overlay { Circle().strokeBorder(.primary.opacity(0.25), lineWidth: 1) }
                .frame(width: 16, height: 16)
                .padding(3)
                .overlay { if isOn { Circle().strokeBorder(Color.accentColor, lineWidth: 2) } }
                .overlay { if isOn { Image(systemName: "checkmark").font(.system(size: 8, weight: .bold)).foregroundStyle(ink.isLight ? .black : .white) } }
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(ink.title).accessibilityLabel(ink.title).accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// 结果与错误说明，以及缩放。
struct StatusBar: View {
    let canvas: Canvas
    let commands: any EditorCommands
    static let height: CGFloat = 28
    var body: some View {
        HStack(spacing: 8) {
            if let busy = canvas.busy {
                ProgressView().controlSize(.mini)
                Text(busy).lineLimit(1)
            }
            // 交接可能要等很久，期间复制的结果照样要看得到。
            if let notice = canvas.notice {
                Image(systemName: notice.isFailure ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                    .foregroundStyle(notice.isFailure ? .orange : .green).accessibilityLabel(notice.isFailure ? "没有完成" : "已完成")
                Text(notice.text).lineLimit(1).truncationMode(.tail).help(notice.text)
            } else if canvas.busy == nil {
                let area = canvas.document.crop ?? canvas.full
                Text(verbatim: "\(Int(area.width)) × \(Int(area.height)) 像素").monospacedDigit().foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            BarButton("缩小", symbol: "minus.magnifyingglass", help: "缩小（⌘-）", isSmall: true) { commands.zoomOut() }
            Menu {
                Button("适合窗口（⌘9）") { commands.fit() }
                Button("实际大小（⌘0）") { commands.zoom(to: 1) }
                Divider()
                ForEach([0.25, 0.5, 2, 4], id: \.self) { zoom in Button("\(Int(zoom * 100))%") { commands.zoom(to: zoom) } }
            } label: { Text("\(Int((canvas.zoom * 100).rounded()))%").monospacedDigit() }
                .menuStyle(.borderlessButton).fixedSize().help("缩放").accessibilityLabel("缩放 \(Int((canvas.zoom * 100).rounded()))%")
            BarButton("放大", symbol: "plus.magnifyingglass", help: "放大（⌘+）", isSmall: true) { commands.zoomIn() }
        }
        .font(.callout)
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct BarButton: View {
    let title: String, symbol: String, isOn: Bool, hasTitle: Bool, help: String, isSmall: Bool, action: () -> Void
    init(_ title: String, symbol: String, isOn: Bool = false, hasTitle: Bool = false, help: String, isSmall: Bool = false, action: @escaping () -> Void) {
        self.title = title; self.symbol = symbol; self.isOn = isOn; self.hasTitle = hasTitle; self.help = help; self.isSmall = isSmall; self.action = action
    }
    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: symbol).font(.system(size: isSmall ? 12 : 14)).frame(minWidth: 18)
                if hasTitle { Text(title).font(.callout) }
            }
            .padding(.horizontal, isSmall ? 2 : 6)
            .frame(height: isSmall ? 20 : 28)
        }
        .buttonStyle(BarButtonStyle(isOn: isOn))
        .help(help).accessibilityLabel(title).accessibilityAddTraits(isOn ? .isSelected : [])
    }
}
private struct BarButtonStyle: ButtonStyle {
    let isOn: Bool
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.isFocused) private var isFocused
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(isOn ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
            .opacity(isEnabled ? 1 : 0.35)
            .background(isOn ? Color.accentColor : configuration.isPressed ? Color.primary.opacity(0.15) : .clear, in: RoundedRectangle(cornerRadius: 6))
            .overlay { if isFocused { RoundedRectangle(cornerRadius: 7).strokeBorder(Color(nsColor: .keyboardFocusIndicatorColor), lineWidth: 3).padding(-2) } }
            .contentShape(RoundedRectangle(cornerRadius: 6))
    }
}
