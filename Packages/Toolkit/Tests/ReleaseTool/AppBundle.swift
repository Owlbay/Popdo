import Foundation
import Updates

/// 一个打好的应用包，只读不启动。
struct AppBundle {
    let url: URL, identifier: String, version: AppVersion, build: Int, minimumSystem: SystemVersion
    /// 没写就是空串。
    let updateKey: String

    init(_ url: URL) throws {
        let info = NSDictionary(contentsOf: url.appending(path: "Contents/Info.plist"))
        func text(_ key: String) -> String { info?[key] as? String ?? "" }
        guard let version = AppVersion(text("CFBundleShortVersionString")), let build = Int(text("CFBundleVersion")), let system = SystemVersion(text("LSMinimumSystemVersion")) else {
            throw Stop("\(url.lastPathComponent) 的 Info.plist 读不了，或版本号、构建号、最低系统写得不对")
        }
        self.url = url; self.version = version; self.build = build; minimumSystem = system
        identifier = text("CFBundleIdentifier"); updateKey = text("PopdoUpdateKey")
    }
}
