import AppKit
import AppWords
import Contracts
import Observation
import SwiftUI

/// 能力 `.prompts`。文字与按钮由组件给，怎么贴、怎么还焦点都归 `Prompt`。
@MainActor final class SystemPrompts: Prompts {
    private let owner: Owner, show: PluginCenterDialogs.Ask
    /// - Parameter show: 弹出提示窗并等待结果，Task 取消时收起，正式用 `DialogHost.show`。测试换成不显示的替身。
    init(owner: Owner, show: @escaping PluginCenterDialogs.Ask) { self.owner = owner; self.show = show }

    func ask(_ question: Question) async -> Answer {
        let escape = question.escape
        assert(escape != nil, "「\(question.title)」：至多三个按钮，恰好一个 .cancel；没有的话要两个按钮、其中的 .primary 写明 isEscape")   // 不译：内部
        let cancel = Answer(button: escape?.id ?? "", choice: question.choice?.selected)
        guard owner.isActive, !Task.isCancelled else { return cancel }
        let picked = QuestionChoice(question.choice?.selected), alert = Self.alert(for: question, picked: picked)
        let response = await owner.untilRevoked { [show] in await show(alert) }
        // 按下的同时被取消或停用，也算取消：组件那边已经不该再往下做了。
        guard owner.isActive, !Task.isCancelled, question.buttons.indices.contains(response.rawValue - 1) else { return cancel }
        return Answer(button: question.buttons[response.rawValue - 1].id, choice: picked.id)
    }

    static func alert(for question: Question, picked: QuestionChoice) -> NSAlert {
        let alert = NSAlert()
        alert.messageText = question.title; alert.informativeText = question.detail ?? ""
        alert.icon = question.icon.flatMap(image) ?? NSApp.applicationIconImage   // macOS 27 起默认的应用图标不显示，要明给。画板 ClipFirst 不带图标，但系统的提示窗去不掉：给空的会留一大块白
        if !question.rows.isEmpty || question.choice != nil {
            let details = NSHostingView(rootView: QuestionDetails(question: question, picked: picked))
            details.frame.size = details.fittingSize
            alert.accessoryView = details
        }
        if question.buttons.count == 1 {
            PluginCenterDialogs.addClose(to: alert)   // 唯一的按钮：回车与 Esc 都是它
            alert.buttons[0].title = question.buttons[0].title; alert.buttons[0].tag = 1
            return alert
        }
        var hasDestructiveKey = false
        for (index, button) in question.buttons.enumerated().reversed() {   // 系统从右往左摆
            let view = alert.addButton(withTitle: button.title)
            view.tag = index + 1   // 结果按标记认，不按第几个
            view.keyEquivalent = ""   // 系统把回车给第一个加的，可它未必是主按钮
            switch button.role {
            case .primary: view.keyEquivalent = "\r"
            case .cancel: view.keyEquivalent = "\u{1B}"
            case .normal: break
            case .destructive:
                view.hasDestructiveAction = true
                // 不接回车，免得连按回车把内容丢了；用与系统相同的 ⌘⌫，两个都危险时给最右边那个。
                if !hasDestructiveKey { view.keyEquivalent = "\u{8}"; view.keyEquivalentModifierMask = .command; view.toolTip = "⌘⌫"; hasDestructiveKey = true }
            }
        }
        if question.buttons.count == 2, let escape = question.escape, escape.isEscape { alert.addEscape(for: alert.buttons.first { $0.keyEquivalent == "\r" }) }
        return alert
    }
    /// 与出错说明窗（`PluginCenterDialogs.warning`）的图标同样大小。
    private static func image(_ icon: Question.Icon) -> NSImage? {
        let (color, name): (NSColor, String?) = switch icon.tone { case .plain: (.quiet, nil); case .warning: (.warning, tr("注意")); case .failure: (.failure, tr("出错")) }
        guard let shape = NSImage(systemSymbolName: icon.symbol, accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 40, weight: .regular).applying(.preferringMonochrome())) else { return nil }
        // 自己上色：用符号的调色，分层的（显示器、键盘）会连里面也填满，画板是线条。
        let image = NSImage(size: shape.size, flipped: false) { shape.draw(in: $0); color.set(); $0.fill(using: .sourceAtop); return true }
        image.cacheMode = .never   // 窗开着时换了深浅色要重画
        image.accessibilityDescription = name
        return image
    }
}

extension NSAlert {
    /// 一颗按钮只能有一个按键，回车已经给了它，Esc 另挂在一颗看不见的上面。
    fileprivate func addEscape(for button: NSButton?) {
        layout()
        let escape = NSButton(title: "", target: button, action: #selector(NSButton.performClick(_:)))
        escape.frame = .zero
        escape.isTransparent = true   // 零尺寸的按钮系统仍会画出一小块底，要整个不画
        escape.keyEquivalent = "\u{1B}"
        escape.refusesFirstResponder = true
        escape.setAccessibilityElement(false)
        window.contentView?.addSubview(escape)
    }
}

extension Owner {
    /// 等一扇窗的答复；Task 取消或组件停用时取消 `work`，由它把窗收起。
    /// 停用不能只指望组件自己的 Task：组件忘了取消时，没人理的窗会把停用拖成「释放失败」。
    @MainActor func untilRevoked<Value: Sendable>(_ work: @escaping @MainActor () async -> Value) async -> Value {
        let showing = Task { await work() }
        let revoked = onRevoke { showing.cancel() }
        defer { revoked.cancel() }
        return await withTaskCancellationHandler { await showing.value } onCancel: { showing.cancel() }
    }
}

/// 单选现在选着哪一项。
@MainActor @Observable final class QuestionChoice {
    var id: String?
    init(_ id: String?) { self.id = id }
}

/// 说明行与单选。有说明行时单选是一个弹出菜单，放在写明的或同名的那一行里（画板 ClipFirst）；没有时逐项列出（画板 WinDialogs）。
struct QuestionDetails: View {
    let question: Question
    @Bindable var picked: QuestionChoice

    var body: some View {
        Group {
            if question.rows.isEmpty {
                if let choice = question.choice {
                    picker(choice, height: 38).pickerStyle(.radioGroup).padding(.horizontal, 12)
                        .frame(minWidth: 228, alignment: .leading)   // 与系统提示窗的正文同宽
                }
            } else {
                VStack(spacing: 0) {
                    ForEach(rows.indices, id: \.self) { index in
                        if index > 0 { Divider().padding(.horizontal, 14) }
                        row(rows[index], choice: index == choiceRow ? question.choice : nil)
                    }
                }.frame(width: 396)
            }
        }
        .background(.quaternary.opacity(0.6), in: .rect(cornerRadius: 10))   // 不用 `CardGroup`：它的底色与提示窗的几乎一样，看不出来
    }
    /// 单选并到第几行：写明了就是那一行，没写的找同名的；都没有就自己占最后一行。
    private var choiceRow: Int? {
        question.choice.map { choice in
            let index = choice.row ?? question.rows.firstIndex { $0.title == choice.label }
            return index.flatMap { question.rows.indices.contains($0) ? $0 : nil } ?? question.rows.count
        }
    }
    private var rows: [Question.Row] {
        guard let choice = question.choice, choiceRow == question.rows.count else { return question.rows }
        return question.rows + [.init(symbol: "", title: choice.label, text: "")]
    }
    private func row(_ row: Question.Row, choice: Question.Choice?) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 16) {
            HStack(spacing: 6) {
                if rows.contains(where: { !$0.symbol.isEmpty }) {
                    Image(systemName: row.symbol).font(.system(size: 13)).frame(width: 17).accessibilityHidden(true)
                }
                Text(row.title).frame(width: titleWidth, alignment: .leading)
            }.foregroundStyle(.secondary)
            if let choice {
                HStack(spacing: 10) {
                    picker(choice).pickerStyle(.menu).fixedSize()
                    Text(row.text).foregroundStyle(.secondary)
                }.padding(.vertical, -4)   // 控件比字高，不让这一行比别的行高
            } else { Text(row.text).lineSpacing(4).fixedSize(horizontal: false, vertical: true) }
            Spacer(minLength: 0)
        }
        .font(.system(size: 13))
        .padding(.horizontal, 14).padding(.vertical, 14)
        .accessibilityElement(children: .contain)
    }
    /// 各行的文字从同一处开始。
    private var titleWidth: CGFloat {
        rows.map { ceil(($0.title as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 13)]).width) }.reduce(44, max)
    }
    private func picker(_ choice: Question.Choice, height: CGFloat? = nil) -> some View {
        Picker(choice.label, selection: $picked.id) {
            ForEach(choice.options, id: \.id) { Text($0.title).frame(height: height).tag(String?.some($0.id)) }
        }.labelsHidden()
    }
}
