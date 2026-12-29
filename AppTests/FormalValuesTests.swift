import AppKit
import Contracts
@testable import Popdo
import Providers
import ScrollEvents
import SpeechCommon
import Testing
@testable import WindowsLayout

/// 应用当测试的宿主时不碰用户正式的东西；正式的几个位置不能变，变了用户的数据就找不着。只算路径，不打开。
@MainActor @Suite struct 正式值与替身 {
    @Test func 当宿主启动时没有装配() throws {
        let delegate = try #require(NSApp.delegate as? AppDelegate)
        #expect(delegate.composition == nil)
    }
    @Test func 正式的位置没有变() {
        let home = URL.homeDirectory.path + "/Library/Application Support/local.popdo.app"
        #expect(AppDelegate.dataFolder.path == home + "/Data" && AppDelegate.lockFile.path == home + "/instance.lock")
        #expect(Bundle.main.bundleIdentifier == "local.popdo.app")   // `UserDefaults.standard` 的域
    }
    /// 什么都不传，按正式的整张登记表装配并启动一次。
    @Test func 不传就是替身() async throws {
        let folder = temporaryFolder(), defaults = try #require(UserDefaults(suiteName: folder.appending(path: "defaults").path))
        defer { try? FileManager.default.removeItem(at: folder) }
        let services = NSApp.servicesProvider as AnyObject?
        let app = Composition(defaults: defaults), other = Composition(defaults: defaults)
        #expect(app.pasteboard.name != .general && app.transport is NoNetwork && app.downloads is NoDownloads && app.permissions is NoPermissions)
        #expect(app.focus !== other.focus)
        let layout = try #require(app.center.catalog.component("windows.layout"))
        let desktop = try app.capabilities.context(for: app.ledger.host, manifest: layout).service(.layoutEnvironment)
        #expect(desktop.windows is NoWindows && ([desktop.displays, desktop.apps, desktop.pointer, desktop.preview] as [Any]).allSatisfy { $0 is NoDesktop })
        #expect(app.capabilities.service(.textInsertion, for: app.ledger.host) is NoInsertion)
        #expect(app.capabilities.service(.scrollEvents, for: app.ledger.host) is NoScroll)
        app.launch()
        #expect(NSApp.servicesProvider as AnyObject? === services)

        let place = try app.data.directory(for: "test.place", kind: .content)
        defer { try? FileManager.default.removeItem(at: place.deletingLastPathComponent().deletingLastPathComponent()) }
        #expect(place.path.hasPrefix(UserDefaults.testFolder.path) && !place.path.hasPrefix(AppDelegate.dataFolder.path))
    }
}
