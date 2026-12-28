import AppKit
import Contracts
import Foundation
import LoginItem
@testable import Popdo
import SwiftUI
import Testing

/// 登录时启动与通用页。登录项全用替身，窗口不上屏。
@MainActor @Suite(.serialized) final class 通用页的常规项 {
    private let folder = temporaryFolder(), shell = RecordingShell(), item = LoginDesk()
    deinit { try? FileManager.default.removeItem(at: folder) }
    private func launch(_ login: (any LoginItem)?) throws -> Composition {
        let app = Composition(shell: shell, defaults: try #require(UserDefaults(suiteName: folder.appending(path: "defaults").path)), dataFolder: folder, permissions: NoPermissions(), focus: FakeDesk().focus, loginItem: login)
        app.dialogs.present = { _, _ in .cancel }   // 绝不真的弹窗
        return app
    }

    @Test func 默认关着_启动不申请_拨了才向系统提() throws {
        let app = try launch(item), login = try #require(app.login)
        #expect(!login.isOn && item.requests.isEmpty)
        login.read(); #expect(!login.isOn && item.requests.isEmpty)
        login.toggle(); #expect(login.isOn && !login.isDenied && item.requests == [true] && item.status == .on)
        login.toggle(); #expect(!login.isOn && item.requests == [true, false] && item.status == .off)
    }
    @Test func 系统没允许_说明并能打开系统设置_允许后回来就好() {
        let login = LoginItemModel(item)
        item.refusal = .denied; item.refused = .needsApproval
        login.toggle(); #expect(login.isDenied && login.isOn && login.status == .needsApproval)   // 已经登记，等批准
        login.openSettings(); #expect(item.opened == 1)
        item.status = .on; login.read(); #expect(login.isOn && !login.isDenied && item.requests == [true])
        // 根本没登记上：开关回到关着。
        item.status = .off; item.refused = .off; login.read(); login.toggle(); #expect(login.isDenied && !login.isOn && !login.canToggle && item.requests == [true, true])
        login.toggle(); #expect(login.isDenied && item.requests == [true, true])                  // 再拨也不反复申请
        login.read(); #expect(!login.isDenied && login.canToggle)
        login.toggle(); #expect(item.requests.count == 3)                                         // 从系统设置回来后可以再试
        // 登记了、等批准的，拨回去仍然撤得掉。
        item.refused = .needsApproval; login.read(); login.toggle(); #expect(login.canToggle && login.isOn)
        item.refusal = nil; login.toggle(); #expect(!login.isOn && item.requests.last == false)
    }
    @Test func 没有设成_开关照系统现在的状态() {
        let login = LoginItemModel(item)
        item.refusal = .failed(code: 4); login.toggle(); #expect(login.error == .failed(code: 4) && !login.isOn && !login.isDenied)
        item.status = .on; login.read(); #expect(login.isOn && login.error == nil)       // 在系统设置里改的也认
        login.toggle(); #expect(login.isOn && login.error == .failed(code: 4))            // 关也没关成
    }

    private func page(_ app: Composition, _ look: NSAppearance.Name = .aqua) -> Offstage {
        Offstage(GeneralPage(appearance: app.appearance, login: app.login, favorites: app.favorites).background(.page), width: 636, height: 560, look)
    }
    @Test func 登录项与常用项_版本号不在这页_拨开关真的改() async throws {
        let app = try launch(item), page = page(app)
        #expect(await eventually { page.texts.contains("4 / 4") })
        for text in ["通用", "登录时启动", "菜单栏常用项"] { #expect(page.texts.contains(text), "缺 \(text)：\(page.texts)") }
        #expect(!page.texts.contains("系统未允许") && !page.texts.contains { $0.hasPrefix("版本") })
        item.refusal = .denied; item.refused = .needsApproval
        let node = try #require(page.elements.first { $0.label == "登录时启动" && [NSAccessibility.Role.checkBox.rawValue, "AXSwitch"].contains($0.role ?? "") })
        node.press()
        #expect(await eventually { page.texts.contains("系统未允许") && page.texts.contains("打开系统设置") } && item.requests == [true])
        item.refusal = nil; item.status = .on
        NotificationCenter.default.post(name: NSApplication.didBecomeActiveNotification, object: NSApp)   // 从系统设置回来
        #expect(await eventually { !page.texts.contains("系统未允许") })
        item.refusal = .failed(code: 1); node.press()
        #expect(await eventually { page.texts.contains("没有设成") })
    }
    /// 英文在最小窗宽下放不下时换排法。中文字短，用更窄的宽度走到同一条路。
    @Test func 一行放不下时_外观分段按内容分宽_登录项的说明换行() throws {
        let app = try launch(item), login = try #require(app.login)
        func segments(in view: NSView) -> [NSSegmentedControl] { (view as? NSSegmentedControl).map { [$0] } ?? view.subviews.flatMap(segments) }
        func picker(_ width: CGFloat) throws -> (distribution: NSSegmentedControl.Distribution, width: CGFloat) {
            let page = Offstage(AppearanceRows(center: app.appearance), width: width, height: 200, .aqua)
            let found = segments(in: try #require(page.window.contentView))
            #expect(found.count == 1)
            let one = try #require(found.first)
            return (one.segmentDistribution, one.frame.width)
        }
        let wide = try picker(600)
        #expect(wide.distribution == .fillEqually)
        let narrow = try picker(wide.width + 60)   // 行名、两侧留白和间距要七十多
        #expect(narrow.distribution == .fit && narrow.width < wide.width)

        item.refused = .needsApproval; item.refusal = .denied; login.toggle()
        func height(_ width: CGFloat) -> CGFloat { NSHostingView(rootView: LoginRow(model: login).frame(width: width)).fittingSize.height }
        #expect(login.isDenied && height(600) == 44 && height(300) > 60)
    }
    @Test func 系统不支持或没给登录项_整行不显示_侧栏也查不到() throws {
        item.isSupported = false
        for app in [try launch(item), try launch(nil)] {
            #expect(!page(app).texts.contains("登录时启动"))
            let general = try #require(app.makeSettings(autosaveName: "").model.entries.first { $0.id == "general" })
            #expect(!general.components.contains { $0.title == "登录时启动" } && general.components.contains { $0.title == "菜单栏常用项" })
        }
        item.isSupported = true
        #expect(try launch(item).makeSettings(autosaveName: "").model.entries.first { $0.id == "general" }?.components.contains { $0.title == "登录时启动" } == true)
    }
}
