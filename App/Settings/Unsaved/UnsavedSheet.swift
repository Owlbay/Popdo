import AppKit
import AppWords
import Contracts
import Look
import PluginRuntime
import SwiftUI

/// 逐项处理未保存内容的窗（规格 7.6）。
@MainActor enum UnsavedSheet {
    typealias Unsaved = (component: ComponentID, item: UnsavedItem)

    /// 形状与 `PluginRuntime.askUnsaved` 相同，多一个场合。返回 nil 即取消：已存的文件保留，其余原样。
    /// Task 被取消时收起窗口、停下正在进行的保存，按「取消」返回。
    /// - Parameters:
    ///   - window: 设置窗。它没开着，或已经贴着一扇时居中独立显示。
    ///   - unsaved: 组件此刻的未保存项，接 `runtime.liveInstance(of:)?.unsaved ?? []`。窗开着时用户可能自己存好或关掉了某一项。
    static func ask(_ items: [Unsaved], for occasion: UnsavedOccasion, in catalog: Catalog, on window: NSWindow? = nil,
                    focus: FocusKeeper, unsaved: @escaping (ComponentID) -> [UnsavedItem]) async -> [ContentVersion: UnsavedDecision]? {
        let model = UnsavedModel(items, for: occasion, in: catalog, unsaved: unsaved)
        let hold = focus.hold()
        defer { hold.end() }   // 先登记的后执行，此时借用的窗口已关掉
        let sheet = makeWindow(model)
        let owner = window.flatMap { $0.isVisible && $0.attachedSheet == nil ? $0 : nil }, parent = owner ?? makeAnchor(sheet.frame.size)
        // AppKit 会一直留着挂过的窗口（已实测，系统提示窗也一样），内容要自己拆掉，否则缩略图和未保存项放不掉。
        defer { sheet.contentViewController = nil; if owner == nil { parent.close() } }
        model.finish = { [weak parent, weak sheet] in
            if let sheet, let parent, sheet.sheetParent === parent { parent.endSheet(sheet, returnCode: $0 ? .OK : .cancel) }
        }
        return await withTaskCancellationHandler {
            if Task.isCancelled { return nil }
            NSApp.comeForward()
            let response = await withCheckedContinuation { done in parent.beginSheet(sheet) { done.resume(returning: $0) } }
            await model.saving?.value
            return response == .OK ? model.decisions : nil
        } onCancel: {
            Task { @MainActor in model.saving?.cancel(); model.finish(false) }
        }
    }
    static func makeWindow(_ model: UnsavedModel) -> NSWindow {
        let content = NSHostingController(rootView: UnsavedView(model: model))
        content.sceneBridgingOptions = .title   // 旁白念的窗口名跟着正文的标题变
        let window = NSWindow(contentViewController: content)
        window.styleMask = .titled   // 没有关闭钮，⌘W 也关不掉：保存进行中不能关窗
        window.title = model.title
        window.backgroundColor = .page
        window.setContentSize(window.contentView!.fittingSize)   // 否则要到显示时才量出大小
        window.isReleasedWhenClosed = false
        return window
    }
    /// 贴图只给挂着 sheet 的窗口让层，所以没有设置窗时也借一个看不见的来挂。与窗一样大，整扇窗才一定落在屏幕里。
    private static func makeAnchor(_ size: CGSize) -> NSWindow {
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.alphaValue = 0
        window.center(); window.orderFrontRegardless()
        return window
    }

    /// 退出前总的问一句用的话：「1 张编辑中的图片、2 张贴图没有保存。」
    static func summary(_ items: [Unsaved], in catalog: Catalog) -> String {
        let kinds = items.map(\.component).reduce(into: [ComponentID]()) { if !$0.contains($1) { $0.append($1) } }
        return tr("\(Words.list(kinds.map { kind in counted(items.count { $0.component == kind }, of: kind, in: catalog) }))没有保存。")
    }
    private static func counted(_ count: Int, of id: ComponentID, in catalog: Catalog) -> String {
        switch id {
        case "capture.editor": tr("\(count) 张编辑中的图片")
        case "capture.pin": tr("\(count) 张贴图")
        default: tr("\(count) 项\(catalog.component(id)?.title ?? id.rawValue)")
        }
    }
}

struct UnsavedView: View {
    let model: UnsavedModel
    /// 再多就滚动，免得窗口高过屏幕、按不到底部的按钮。露半行表示下面还有。
    private static let rowHeight: CGFloat = 58, limit = 6.5

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(model.title).font(.system(size: 15, weight: .semibold)).accessibilityAddTraits(.isHeader)
            if Double(model.rows.count) > Self.limit {
                // 常驻的滚动条会把卡片挤窄，与底部按钮对不齐。
                ScrollView { list }.scrollIndicators(.never).frame(height: Self.rowHeight * Self.limit).clipShape(.rect(cornerRadius: 10))
            } else { list }
            // 别的语言里四个按钮排不下时分两行，不截字。
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { bulk; Spacer(); answers }
                VStack(spacing: 8) { HStack(spacing: 8) { bulk; Spacer() }; HStack(spacing: 8) { Spacer(); answers } }
            }
        }
        .controlSize(.large)
        .disabled(model.isSaving)
        .padding(20)
        .frame(width: 520)
        .navigationTitle(model.title)
        .task {
            // 没有现成的通知可等：贴图让层时不接键盘，关掉它这扇窗收不到焦点变化；写文件也晚于保存面板收起。
            while !Task.isCancelled { model.refresh(); try? await Task.sleep(for: .milliseconds(500)) }
        }
    }
    @ViewBuilder private var bulk: some View {
        destructive(tr("全部放弃"), run: model.discardAll).disabled(model.isSettled)
        Button(tr("全部保存…"), action: model.saveAll).disabled(model.isSettled)
    }
    @ViewBuilder private var answers: some View {
        Button(tr("取消"), action: model.cancel).keyboardShortcut(.cancelAction)
        Button(model.occasion.action, action: model.confirm).keyboardShortcut(.defaultAction).disabled(!model.isSettled)
    }
    private var list: some View { CardGroup { ForEach(model.rows) { row($0).frame(height: Self.rowHeight) } } }

    private func row(_ row: UnsavedModel.Row) -> some View {
        let isDimmed = !row.isSaved && (row.isDiscarded || row.isGone), isFailure = row.failure != nil && !row.isSettled
        return HStack(spacing: 10) {
            thumbnail(row).opacity(isDimmed ? 0.45 : 1).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(row.item.title).font(.system(size: 13)).foregroundStyle(isDimmed ? .quiet : .primary)
                if let detail = row.detail {
                    Text(detail).font(.system(size: 12, weight: isFailure ? .medium : .regular)).foregroundStyle(isFailure ? AnyShapeStyle(.failure) : AnyShapeStyle(.quiet))
                        .lineLimit(isFailure ? 2 : 1).help(detail)   // 失败的后半句常是该怎么办，不能截掉
                }
            }
            .lineLimit(1)
            Spacer(minLength: 0)
            Group {
                if row.isSaved {
                    Label(tr("已保存"), systemImage: "checkmark").labelStyle(Tight(spacing: 4)).font(.system(size: 12, weight: .medium)).foregroundStyle(.success)
                } else if row.isGone {
                } else if row.isDiscarded {
                    Button { model.setDiscarded(false, row.id) } label: { Label(tr("撤销"), systemImage: "arrow.uturn.backward").labelStyle(Tight(spacing: 6)) }
                        .accessibilityLabel(tr("撤销放弃「\(row.item.title)」"))
                } else {
                    destructive(tr("放弃")) { model.setDiscarded(true, row.id) }.accessibilityLabel(tr("放弃「\(row.item.title)」"))
                    let isFirst = row.failure == nil
                    Button(isFirst ? tr("保存…") : tr("换个位置…")) { model.save(row.id) }.accessibilityLabel(isFirst ? tr("保存…「\(row.item.title)」") : tr("换个位置…「\(row.item.title)」"))
                }
            }
            .fixedSize()
        }
        .padding(.horizontal, 14)
    }
    @ViewBuilder private func thumbnail(_ row: UnsavedModel.Row) -> some View {
        if let image = row.item.thumbnail {
            Image(decorative: image, scale: 1).resizable().interpolation(.high).scaledToFill()
                .frame(width: 56, height: 36).clipShape(.rect(cornerRadius: 5))
                .overlay { RoundedRectangle(cornerRadius: 6).inset(by: -1).strokeBorder(.black.opacity(0.18)) }
        } else { Image(systemName: row.symbol).font(.system(size: 17)).frame(width: 56, height: 36) }
    }
    private func destructive(_ title: String, run: @escaping () -> Void) -> some View {
        Button(role: .destructive, action: run) { FailureText(text: title) }
    }
}
/// 按钮上的红字。自己指定了颜色，停用时系统就不再调淡，要自己来。
private struct FailureText: View {
    let text: String
    @Environment(\.isEnabled) private var isEnabled
    var body: some View { Text(text).foregroundStyle(.failure.opacity(isEnabled ? 1 : 0.4)) }
}
/// 图标与文字的距离照画板，系统的默认间距偏大。
private struct Tight: LabelStyle {
    let spacing: CGFloat
    func makeBody(configuration: Configuration) -> some View { HStack(spacing: spacing) { configuration.icon; configuration.title } }
}
