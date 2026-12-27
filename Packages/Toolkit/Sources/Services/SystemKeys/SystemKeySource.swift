import Carbon.HIToolbox
import Foundation
import Words

/// 读系统的几处都在这个口后面，返回系统给的原样数据，换算在 `SystemKeyRules.swift`。测试喂虚构的，不读真机。
protocol SystemKeySource: Sendable {
    /// 系统现在的快捷键，没有编号也没有名称。
    func enabledKeys() -> [[String: Any]]
    /// 用户改过的系统快捷键，按编号。
    func keyChanges() -> [String: Any]
    func services() -> [DeclaredService]
    /// 用户改过的服务，按 `DeclaredService.id`。
    func serviceChanges() -> [String: Any]
    /// 用户为「所有应用」加的菜单标题与键。
    func appShortcuts() -> [String: Any]
}

struct DeclaredService {
    /// 用户的改动按「应用编号 - 标题 - 消息」存，标题是没翻译过的那个。快速操作没有应用编号，系统写成 (null)。
    let id: String
    /// 声明里写的键，没有就是 nil。
    let key: String?
    /// 菜单里看到的标题。要读对方的翻译表，只对有键的才取。
    let title: () -> String
    init(bundle: String?, name: String, message: String, key: String?, title: @escaping () -> String) {
        id = "\(bundle ?? "(null)") - \(name) - \(message)"; self.key = key; self.title = title
    }
}

struct LiveSystemKeys: SystemKeySource {
    func enabledKeys() -> [[String: Any]] {
        var raw: Unmanaged<CFArray>?
        guard CopySymbolicHotKeys(&raw) == noErr else { return [] }
        return raw?.takeRetainedValue() as? [[String: Any]] ?? []
    }
    func keyChanges() -> [String: Any] { Self.preference("AppleSymbolicHotKeys", in: "com.apple.symbolichotkeys" as CFString) }
    func serviceChanges() -> [String: Any] { Self.preference("NSServicesStatus", in: "pbs" as CFString) }
    /// 只读全局域。各应用自己的那一份不读，它可能在沙盒容器里，读了会弹出授权。
    func appShortcuts() -> [String: Any] { Self.preference("NSUserKeyEquivalents", in: kCFPreferencesAnyApplication) }
    private static func preference(_ key: String, in domain: CFString) -> [String: Any] {
        CFPreferencesCopyValue(key as CFString, domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost) as? [String: Any] ?? [:]
    }

    /// 应用与服务所在的目录，最后两处放的是「快速操作」。只看一层。
    private static let directories = ["/Applications", "/Applications/Utilities", "/System/Applications", "/System/Applications/Utilities",
                                      "/System/Library/CoreServices", "/System/Library/Services", "/Library/Services", NSHomeDirectory() + "/Library/Services"]
    func services() -> [DeclaredService] {
        Self.directories.flatMap { directory in
            ((try? FileManager.default.contentsOfDirectory(atPath: directory)) ?? []).flatMap { Self.services(in: URL(filePath: directory).appending(path: $0)) }
        }
    }
    static func services(in bundle: URL) -> [DeclaredService] {
        guard ["app", "service", "workflow"].contains(bundle.pathExtension),
              let data = FileManager.default.contents(atPath: bundle.appending(path: "Contents/Info.plist").path(percentEncoded: false)),
              let info = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let list = info["NSServices"] as? [[String: Any]] else { return [] }
        return list.compactMap { item in
            guard let name = (item["NSMenuItem"] as? [String: Any])?["default"] as? String, let message = item["NSMessage"] as? String else { return nil }
            return DeclaredService(bundle: info["CFBundleIdentifier"] as? String, name: name, message: message,
                                   key: (item["NSKeyEquivalent"] as? [String: Any])?["default"] as? String) {
                // 标题里的这个占位由系统换成用户选的搜索引擎，换算办法没有公开。
                (Bundle(url: bundle)?.localizedString(forKey: name, value: name, table: "ServicesMenu") ?? name)
                    .replacing("%WebSearchProvider@", with: tr("搜索引擎"))
            }
        }
    }
}
