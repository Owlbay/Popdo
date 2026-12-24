import AppKit
import SwiftUI

/// 设置窗口：左侧栏加一页内容。首次打开时才创建内容，关闭后交还焦点。
@MainActor final class TapSettingsWindow: NSObject, NSWindowDelegate {
    let model: SidebarModel
    private(set) var window: NSWindow?
    let autosaveName: String
    private let focus: FocusKeeper, shortcuts: ShortcutModel?, onPresented: (Bool) -> Void
    private var hold: FocusKeeper.Hold?

    /// - Parameters:
    ///   - autosaveName: 不能用旧窗口的 `settings`，否则老用户会沿用它的 780 × 580。
    ///   - shortcuts: 给各页里 `ShortcutCap`、`TriggerPicker` 用的模型。
    ///   - onPresented: 打开时 true，关掉时 false。各页共用的模型由它启停。
    ///   - entries: 全部页面，按显示次序。会反复调用，只读状态，不做别的。
    init(focus: FocusKeeper = .shared, autosaveName: String = "tapSettings", shortcuts: ShortcutModel? = nil, onPresented: @escaping (Bool) -> Void = { _ in },
         entries: @escaping () -> [SidebarEntry]) {
        model = SidebarModel(entries: entries); self.focus = focus; self.autosaveName = autosaveName; self.shortcuts = shortcuts; self.onPresented = onPresented
    }

    /// - Parameter page: nil 保持上次停留的页。平时不列的页也用它打开。
    func present(_ page: String? = nil) {
        let wasPresented = model.isPresented
        if !wasPresented { onPresented(true) }   // 先让模型读到数据，页面首次显示就是对的
        model.open(page)
        let window = self.window ?? make()
        self.window = window
        if hold == nil { hold = focus.hold(window) }
        NSApp.comeForward()
        window.makeKeyAndOrderFront(nil)
        window.recalculateKeyViewLoop()   // 窗口刚出来时系统有时还没算 Tab 的次序，紧接着按的第一下会没有反应（实测 6 次丢 3 次），所以先算一次
        // 打开就能用方向键换页。要等窗口显示之后，早了不起作用；已经开着、又没要换页时，不打断页里正在做的事。
        if !wasPresented || page != nil { model.focusList() }
    }
    private func make() -> NSWindow {
        let content = NSHostingController(rootView: TapSettingsView(model: model) { [weak self] in self?.window?.title = $0 }.shortcutControls(shortcuts))
        content.safeAreaRegions = []   // 内容铺到窗口顶边；不去掉的话，最小高度还要加上标题栏
        let window = NSWindow(contentViewController: content)
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.title = model.current?.title ?? "设置"   // 不显示，给旁白和窗口菜单用
        window.isReleasedWhenClosed = false
        window.setContentSize(CGSize(width: 820, height: 560))
        window.center()
        window.setFrameAutosaveName(autosaveName)
        window.initialFirstResponder = window.contentView   // 不指定的话，AppKit 会抢先把焦点放进查找框
        window.delegate = self
        return window
    }
    func windowWillClose(_ notification: Notification) {
        guard model.isPresented else { return }
        model.close(); onPresented(false)
        hold?.end(); hold = nil
    }
}

struct TapSettingsView: View {
    let model: SidebarModel
    /// 不用 `navigationTitle`：它会把藏起来的标题栏文字又显示出来。
    let setTitle: (String) -> Void
    var body: some View {
        HStack(spacing: 0) {
            SidebarView(model: model)
            ScrollViewReader { scroll in
                Group {
                    if model.isPresented, let page = model.current { page.content().id(page.id) }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .task(id: model.mark) { if let mark = model.mark { scroll.scrollTo(mark) } }   // 换页时等新页摆好再滚
            }
            .environment(\.searchMark, model.mark)
            .background(Color(nsColor: .textBackgroundColor))
        }
        .frame(minWidth: 640, minHeight: 420)   // 窗口自己的最小尺寸会被 SwiftUI 按内容改掉，只能写在这里
        .onChange(of: model.current?.title) { if let title = model.current?.title { setTitle(title) } }
        // 与系统各应用一致的查找键。
        .background { if model.current?.hasFind != true { Button("查找") { model.find() }.keyboardShortcut("f").hidden() } }
    }
}
