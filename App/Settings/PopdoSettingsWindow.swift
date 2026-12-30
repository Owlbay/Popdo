import AppKit
import AppWords
import Look
import SwiftUI

/// 设置窗口：左侧栏加一页内容。首次打开时才创建内容，关闭后交还焦点。
@MainActor final class PopdoSettingsWindow: NSObject, NSWindowDelegate {
    let model: SidebarModel
    private(set) var window: NSWindow?
    let autosaveName: String
    private let focus: FocusKeeper, shortcuts: ShortcutModel?, onPresented: (Bool) -> Void
    private var hold: FocusKeeper.Hold?
    /// 正式的那扇用的名字。不能用旧窗口的 `settings`，否则老用户会沿用它的 780 × 580。
    static let savedName = "popdoSettings"

    /// - Parameters:
    ///   - autosaveName: 窗口位置存在这个名字下；测试给空的。
    ///   - shortcuts: 给各页里 `ShortcutCap`、`TriggerPicker` 用的模型。
    ///   - onPresented: 打开时 true，关掉时 false。各页共用的模型由它启停。
    ///   - entries: 全部页面，按显示次序。会反复调用，只读状态，不做别的。
    init(focus: FocusKeeper, autosaveName: String, shortcuts: ShortcutModel? = nil, onPresented: @escaping (Bool) -> Void = { _ in },
         entries: @escaping () -> [SidebarEntry]) {
        model = SidebarModel(entries: entries); self.focus = focus; self.autosaveName = autosaveName; self.shortcuts = shortcuts; self.onPresented = onPresented
    }

    /// - Parameter page: nil 保持上次停留的页。平时不列的页也用它打开。
    func present(_ page: String? = nil) {
        let wasPresented = model.isPresented
        let window = prepare(page)
        if hold == nil { hold = focus.hold(window) }
        NSApp.comeForward()
        window.makeKeyAndOrderFront(nil)
        window.recalculateKeyViewLoop()   // 窗口刚出来时系统有时还没算 Tab 的次序，紧接着按的第一下会没有反应（实测 6 次丢 3 次），所以先算一次
        // 打开就能用方向键换页。要等窗口显示之后，早了不起作用；已经开着、又没要换页时，不打断页里正在做的事。
        if !wasPresented || page != nil { model.focusList() }
    }
    /// 备好窗口、停到要去的页，不显示。
    func prepare(_ page: String? = nil) -> NSWindow {
        if !model.isPresented { onPresented(true) }   // 先让模型读到数据，页面首次显示就是对的
        // 先建窗再打开页面：建窗时先画的那一遍还没有大小，页面若在那时出现，要去的那一块滚不过去，之后也不会再滚（实测）。
        let window = self.window ?? make()
        self.window = window
        model.open(page)
        window.contentView?.layoutSubtreeIfNeeded()   // 页面也当场摆好：窗口一显示就要算 Tab 的次序，那时没有它的话，从列表按 Tab 会绕回查找框（实测）
        return window
    }
    /// 只建好，不显示。
    func make() -> NSWindow {
        let size = CGSize(width: 820, height: 560)
        let content = NSHostingView(rootView: PopdoSettingsView(model: model) { [weak self] in self?.window?.title = $0 }.shortcutControls(shortcuts))
        content.safeAreaRegions = []   // 内容铺到窗口顶边
        content.sizingOptions = []     // 大小由窗口定
        // 先画一遍侧栏（页面还没打开，见 `prepare`）：侧栏靠「次数变了」知道要接焦点，第一遍还没画时发的请求会被当成起点，焦点就丢了（实测）。
        // 这时先不给大小：按真的大小先画，窗口一出来就按键时，SwiftUI 更常漏接列表里的 Esc（实测 100 次里漏 53 次，不给大小漏 30 次）；漏掉的由 `SidebarWindow` 接住。
        content.layoutSubtreeIfNeeded()
        content.frame.size = size
        let window = SidebarWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: true)
        window.escape = { [model] in model.clearStep() }
        window.contentView = RevealContainer(content)
        window.contentMinSize = CGSize(width: 640, height: 420)
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.title = model.current?.title ?? tr("设置")   // 不显示，给旁白和窗口菜单用
        window.isReleasedWhenClosed = false
        window.center()
        window.setFrameAutosaveName(autosaveName)
        window.initialFirstResponder = content   // 不指定的话，AppKit 会抢先把焦点放进查找框
        window.autorecalculatesKeyViewLoop = true   // 宿主视图直接当内容视图时会自己打开，隔着容器就不会；关着时换过页后，从列表按 Tab 没有反应（实测）
        window.delegate = self
        return window
    }
    func windowWillClose(_ notification: Notification) {
        guard model.isPresented else { return }
        model.close(); onPresented(false)
        hold?.end(); hold = nil
    }
}

/// 列表刚接到焦点的那一会儿，SwiftUI 还没记下焦点在哪，侧栏的 `onExitCommand` 收不到 Esc，它没人接，一直传到窗口（实测），所以在这里补上。
private final class SidebarWindow: NSWindow {
    var escape: () -> Bool = { false }
    override func keyDown(with event: NSEvent) {
        // 页里也可能有列表，只管侧栏的那个。
        if event.keyCode == 53, event.modifierFlags.isDisjoint(with: [.command, .option, .control, .shift]),
           let list = firstResponder as? NSTableView, list.convert(list.bounds, to: nil).maxX <= SidebarView.width, escape() { return }
        super.keyDown(with: event)
    }
}

struct PopdoSettingsView: View {
    let model: SidebarModel
    /// 不用 `navigationTitle`：它会把藏起来的标题栏文字又显示出来。
    let setTitle: (String) -> Void
    var body: some View {
        let current = model.current, mark = model.mark
        HStack(spacing: 0) {
            SidebarView(model: model)
            ScrollViewReader { scroll in
                Group {
                    if model.isPresented, let page = current { page.content().id(page.id) }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .task(id: mark) { if let mark { scroll.scrollTo(mark) } }   // 换页时等新页摆好再滚
            }
            .environment(\.searchMark, mark)
            .background(.page)
        }
        .background { if let title = current?.title { TitleSetter(title: title, set: setTitle) } }
        // 与系统各应用一致的查找键。
        .background { if current?.hasFind != true { Button(tr("查找")) { model.find() }.keyboardShortcut("f").hidden() } }
    }
}

/// 标题跟着当前页。不用 `onChange`、`task(id:)`：连按方向键时两次换页落在同一帧，它们会丢掉后一次，标题停在上一页（实测）。
private struct TitleSetter: NSViewRepresentable {
    let title: String, set: (String) -> Void
    func makeNSView(context: Context) -> NSView { NSView() }
    func updateNSView(_ view: NSView, context: Context) { set(title) }
}
