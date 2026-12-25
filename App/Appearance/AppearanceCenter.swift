import AppKit
import AppWords
import Combine
import Contracts
@_spi(Appearance) import Look
import SwiftUI

/// 外观，与主题各选各的。编号存进偏好，不改。
enum AppearanceMode: String, Codable, CaseIterable {
    case system, light, dark

    var title: String { switch self { case .system: tr("跟随系统"); case .light: tr("浅色"); case .dark: tr("深色") } }
    /// 设给整个应用的；跟随系统时为空。
    var appearance: NSAppearance? {
        switch self { case .system: nil; case .light: NSAppearance(named: .aqua); case .dark: NSAppearance(named: .darkAqua) }
    }
}

/// 从哪个控件的哪一点选的，点用控件自己的坐标。鼠标、键盘、旁白选同一格时相同。
struct AppearanceOrigin {
    let view: NSView, point: CGPoint
}

/// 外观管理要碰的整个应用与系统开关，测试传自己的。
@MainActor struct AppearanceSystem {
    /// 菜单栏图标跟菜单栏自己的深浅，不算在内。
    var windows: () -> [NSWindow] = { NSApp.windows.filter { !$0.className.hasPrefix("NSStatusBar") } }
    var setAppearance: (NSAppearance?) -> Void = { NSApp.appearance = $0 }
    /// 应用现在实际的外观。
    var appearance: () -> NSAppearance = { NSApp.effectiveAppearance }
    /// 应用实际的外观变了，系统自己换深浅也在内。
    var appearanceChanges: () -> AnyPublisher<Void, Never> = { NSApp.publisher(for: \.effectiveAppearance, options: []).map { _ in }.eraseToAnyPublisher() }
    var increasesContrast: () -> Bool = { NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast }
    var reducesTransparency: () -> Bool = { NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency }
    /// 发上面两个开关的变化。
    var notifications = NSWorkspace.shared.notificationCenter
}

/// 外观与主题：记住用户的选择，换的时候让所有窗口一起跟上。
@MainActor @Observable final class AppearanceCenter {
    private struct Choice: Codable { var mode = AppearanceMode.system, theme = "" }

    let themes: [Theme]
    private var choice: Choice
    private let preferences: any Preferences, system: AppearanceSystem
    @ObservationIgnored private var watches: [AnyCancellable] = []
    @ObservationIgnored private var isApplying = false

    /// 读不出来时用默认值，不提示；下次选择时覆盖，原数据由 `PreferenceVault` 另存。
    init(preferences: any Preferences, themes: [Theme] = Theme.all, system: AppearanceSystem = AppearanceSystem()) {
        self.preferences = preferences; self.themes = themes; self.system = system
        choice = (try? preferences.load(Choice.self) { _, _ in throw ActionError.stale }) ?? Choice()
    }

    var mode: AppearanceMode { choice.mode }
    /// 编号不认识（那套后来去掉了）时是默认主题。
    var theme: Theme { theme(of: choice) }
    private func theme(of choice: Choice) -> Theme { themes.first { $0.id == choice.theme } ?? themes[0] }

    /// 启动时调一次，要早于任何窗口出现。
    func start() {
        apply()
        watches = [
            system.appearanceChanges().sink { [weak self] in MainActor.assumeIsolated { self?.systemChanged() } },
            system.notifications.publisher(for: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification).sink { [weak self] _ in
                MainActor.assumeIsolated { self?.optionsChanged() }
            },
        ]
    }

    func choose(_ mode: AppearanceMode, from origin: AppearanceOrigin) { change(Choice(mode: mode, theme: choice.theme), from: origin) }
    /// 搜索里换的没有控件可展开，不带动画。
    func choose(_ mode: AppearanceMode) { change(Choice(mode: mode, theme: choice.theme), from: nil) }
    func choose(_ theme: Theme, from origin: AppearanceOrigin) { change(Choice(mode: choice.mode, theme: theme.id), from: origin) }

    /// 选的和现在看起来一样也照做：只存不设的话，系统是深色时从「跟随系统」改「深色」，天亮后会自己变回浅色。
    private func change(_ new: Choice, from origin: AppearanceOrigin?) {
        let container = origin.flatMap { RevealContainer.around($0.view) }, cover = container.flatMap { looksDifferent(new) ? $0.hold() : nil }
        choice = new
        apply()
        try? preferences.save(new)
        if let cover, let origin { container?.open(cover, from: origin) }
    }
    /// 换了以后看起来会不会变。
    private func looksDifferent(_ new: Choice) -> Bool {
        let now = isDark
        return theme(of: new) != theme || (new.mode == mode ? now : willBeDark(new.mode)) != now
    }
    private var isDark: Bool { [.darkAqua, .accessibilityHighContrastDarkAqua].contains(system.appearance().name) }
    private func willBeDark(_ new: AppearanceMode) -> Bool {
        guard new == .system else { return new == .dark }
        // 放开一下，看系统现在是深是浅，马上放回。都在同一轮里，画面不变（实测）。
        var isSystemDark = false
        still { system.setAppearance(nil); isSystemDark = isDark; system.setAppearance(mode.appearance) }
        return isSystemDark
    }
    private func apply() {
        isApplying = true; defer { isApplying = false }
        still {
            system.setAppearance(mode.appearance)
            LookState.apply(look)
        }
        followAppearance()
        refresh()
    }
    private var look: LookState { LookState(theme: theme, increasesContrast: system.increasesContrast(), reducesTransparency: system.reducesTransparency()) }

    private func systemChanged() {
        guard mode == .system, !isApplying else { return }   // 自己设外观时也会收到，后面几步在 `apply` 里做
        followAppearance()
        refresh()
    }
    private func optionsChanged() {
        guard look != LookState.current else { return }      // 「减弱动态效果」等也发同一个通知
        still { LookState.apply(look) }
        refresh()
    }

    /// 从没上过屏的窗口不会自己跟着应用换，设一次再清空就会（实测）。
    private func followAppearance() {
        let now = system.appearance()
        for window in system.windows() where !window.isVisible && window.appearance == nil && window.effectiveAppearance.name != now.name {
            window.appearance = now
            window.appearance = nil
        }
    }
    private func refresh() { system.windows().forEach(LookState.refresh) }

    /// 关掉 SwiftUI 与图层两种动画，否则颜色会慢慢过渡过去。
    private func still(_ body: () -> Void) {
        var transaction = Transaction()
        transaction.disablesAnimations = true
        CATransaction.begin(); defer { CATransaction.commit() }
        CATransaction.setDisableActions(true)
        withTransaction(transaction, body)
    }
}
