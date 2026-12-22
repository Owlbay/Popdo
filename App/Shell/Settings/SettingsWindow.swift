import AppKit
import Contracts
import SwiftUI

/// 设置里的一页。各卡只交出这个值，框架不认识具体内容。
struct SettingsPage: Identifiable {
    let id: String, title: String, symbol: String
    let content: @MainActor () -> AnyView
    init(_ id: String, _ title: String, symbol: String, @ViewBuilder content: @escaping @MainActor () -> some View) {
        self.id = id; self.title = title; self.symbol = symbol
        self.content = { AnyView(content()) }
    }
}

@MainActor @Observable final class SettingsModel {
    let pages: [SettingsPage]
    var selection: String?
    /// 窗口关掉后只是藏起来，页面要自己拆掉：否则它会一直跟着状态变化刷新、读占用（A30）。
    var isPresented = false
    init(pages: [SettingsPage]) { self.pages = pages; selection = pages.first?.id }
    var page: SettingsPage? { pages.first { $0.id == selection } }
}

/// 设置窗口。首次打开时才创建内容，关闭后交还焦点。
@MainActor final class SettingsWindow: NSObject, NSWindowDelegate {
    let model: SettingsModel
    private(set) var window: NSWindow?
    private let focus: FocusKeeper
    private var hold: FocusKeeper.Hold?
    init(pages: [SettingsPage], focus: FocusKeeper = .shared) { model = SettingsModel(pages: pages); self.focus = focus }

    /// - Parameter page: nil 保持上次停留的页。
    func present(_ page: String? = nil) {
        if let page { model.selection = page }
        model.isPresented = true
        let window = self.window ?? make()
        self.window = window
        if hold == nil { hold = focus.hold(window) }
        NSApp.comeForward()
        window.makeKeyAndOrderFront(nil)
    }
    private func make() -> NSWindow {
        let window = NSWindow(contentViewController: NSHostingController(rootView: SettingsView(model: model)))
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        window.title = model.page?.title ?? "设置"   // SwiftUI 要到换页时才写标题，首次显示前先给一个
        window.isReleasedWhenClosed = false
        window.setContentSize(CGSize(width: 780, height: 580))
        window.center()
        window.setFrameAutosaveName("settings")
        window.delegate = self
        return window
    }
    func windowWillClose(_ notification: Notification) { model.isPresented = false; hold?.end(); hold = nil }
}

struct SettingsView: View {
    @Bindable var model: SettingsModel
    @FocusState private var isSidebarFocused: Bool
    var body: some View {
        NavigationSplitView {
            List(model.pages, selection: $model.selection) { Label($0.title, systemImage: $0.symbol) }
                .navigationSplitViewColumnWidth(190)
                .toolbar(removing: .sidebarToggle)
                .focused($isSidebarFocused)
                .accessibilityLabel("设置分类")
        } detail: {
            if model.isPresented, let page = model.page { page.content().navigationTitle(page.title).id(page.id) }
        }
        .frame(minWidth: 640, minHeight: 420)   // 窗口自己的最小尺寸会被 SwiftUI 按内容改掉，只能写在这里
        .onAppear { isSidebarFocused = true }   // 打开就能用方向键换页
    }
}
