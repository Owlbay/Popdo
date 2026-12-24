import AppKit
import Look
import SwiftUI

/// 屏幕示意图：十个角和边各一个按钮，显示拖到那里放成什么，点开换一个。
struct ZoneMap: View {
    let model: LayoutSettingsModel
    @Environment(\.colorScheme) private var scheme
    private static let button = CGSize(width: 66, height: 46), inset: CGFloat = 8

    var body: some View {
        GeometryReader { place in
            ForEach(HotZone.allCases, id: \.self) { zone in
                ZoneButton(model: model, zone: zone).frame(width: Self.button.width, height: Self.button.height).position(Self.center(of: zone, in: place.size))
            }
        }
        .frame(maxWidth: 520).frame(height: 262)
        .background(scheme == .dark ? Color.page : .control, in: .rect(cornerRadius: 12))
        .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(.controlStrong) }
        .accessibilityElement(children: .contain).accessibilityLabel("屏幕的角和边")
    }
    private static func center(of zone: HotZone, in size: CGSize) -> CGPoint {
        let near = CGPoint(x: inset + button.width / 2, y: inset + button.height / 2), far = CGPoint(x: size.width - near.x, y: size.height - near.y)
        return switch zone {
        case .topLeft: near
        case .top: CGPoint(x: size.width / 2, y: near.y)
        case .topRight: CGPoint(x: far.x, y: near.y)
        case .left: CGPoint(x: near.x, y: size.height / 2)
        case .right: CGPoint(x: far.x, y: size.height / 2)
        case .bottomLeft: CGPoint(x: near.x, y: far.y)
        case .bottomFirst: CGPoint(x: size.width * 0.3, y: far.y)
        case .bottomCenter: CGPoint(x: size.width / 2, y: far.y)
        case .bottomLast: CGPoint(x: size.width * 0.7, y: far.y)
        case .bottomRight: far
        }
    }
}

private struct ZoneButton: View {
    let model: LayoutSettingsModel, zone: HotZone
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let current = model.settings.action(at: zone)
        Menu {
            // 现在用着的排第一；设成不吸附时第一项是默认的，方便改回去。
            item(current ?? zone.standard, current)
            if zone.isBottomPart, current != .bottomHalf { item(.bottomHalf, current) }
            Menu("其他布局") { ForEach(ZoneMenu.others(at: zone, current: current), id: \.self) { item($0, current) } }
            Divider()
            item(nil, current)
        } label: {
            ZoneGlyph(action: current, size: CGSize(width: 42, height: 28)).foregroundStyle(.quiet)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(scheme == .dark ? Color.control : .page, in: .rect(cornerRadius: 8))
                .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(.controlStrong) }
                .contentShape(.rect(cornerRadius: 8))
                // 名字要写在里面：示意图对旁白是隐藏的，里面什么都没有时整个按钮会从旁白里消失。
                .accessibilityElement(children: .ignore).accessibilityLabel(ZoneMenu.name(of: zone, current))
        }
        .menuStyle(.button).buttonStyle(Bare()).menuIndicator(.hidden).help(ZoneMenu.name(of: zone, current)).accessibilityIdentifier("windows.zone.\(zone.rawValue)")
    }
    private func item(_ action: LayoutAction?, _ current: LayoutAction?) -> some View {
        Toggle(isOn: Binding { action == current } set: { _ in model.update { $0.set(action, at: zone) } }) {
            Label { Text(ZoneMenu.title(action)) } icon: { Image(nsImage: ZoneMenu.image(action)) }
        }
    }
}

/// 系统的 plain 样式禁用时会自己变淡，和整块的变淡叠在一起就看不清了。
private struct Bare: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { configuration.label }
}

/// 角和边的菜单里有什么。
@MainActor enum ZoneMenu {
    static func title(_ action: LayoutAction?) -> String { action?.title() ?? "不吸附" }
    /// 旁白念的，也是悬停提示，如「下边中段：中三分之一」。
    static func name(of zone: HotZone, _ action: LayoutAction?) -> String { "\(zone.title)：\(title(action))" }
    /// 「其他布局」：前面已经列出来的不重复。
    static func others(at zone: HotZone, current: LayoutAction?) -> [LayoutAction] {
        LayoutAction.allCases.filter { $0.canSnap && $0 != current ?? zone.standard && !(zone.isBottomPart && $0 == .bottomHalf) }
    }
    private static var images: [LayoutAction?: NSImage] = [:]
    /// 菜单里只有 24×16，画不清楚的换成系统图标。
    static func image(_ action: LayoutAction?) -> NSImage {
        if let image = images[action] { return image }
        let symbol = switch action {
        case nil: "xmark"
        case .maxHeight: action?.symbol
        default: String?.none
        }
        let image = if let symbol { NSImage(systemSymbolName: symbol, accessibilityDescription: nil) } else {
            { let renderer = ImageRenderer(content: ZoneGlyph(action: action, size: CGSize(width: 24, height: 16))); renderer.scale = 2; return renderer.nsImage }()
        }
        image?.isTemplate = true
        images[action] = image
        return image ?? NSImage()
    }
}
