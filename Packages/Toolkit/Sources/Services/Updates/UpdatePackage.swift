import Foundation
import Security

/// 已经下载、解开、核对过的新版本，等着替换。
public struct StagedUpdate: Equatable, Sendable {
    public let app: URL, manifest: UpdateManifest
    /// 刚解开时算的代码哈希，管着包里的每个文件。
    let codeHash: Data
    /// 连同 `app` 在内的临时目录，不要了就整个删掉。
    let folder: URL
    public var version: AppVersion { manifest.version }

    /// 还是不是刚下载的那一份。从下载好到替换之间文件可能变了，所以替换前、拷到别处之后都要再查一次。会读完整个包，不要在主线程调用。
    /// - Parameter place: 拷到了别处时传那里，不传就查 `app`。
    public func verify(at place: URL? = nil) throws(UpdateError) {
        // 谁都能给另一份包补上 ad hoc 签名，标识和版本也能照抄，只有哈希抄不了。
        guard try manifest.verifyPackage(at: place ?? app) == codeHash else { throw .wrongPackage }
    }
}

extension UpdateManifest {
    static let bundleIdentifier = "local.popdo.app"

    /// 磁盘上的这份应用是不是清单说的那一份：标识、版本、构建号、架构，以及代码签名完整。
    /// 会读完整个包，不要在主线程调用。
    /// - Parameter app: 目录名不必是 `Popdo.app`。
    /// - Returns: 代码哈希，用来认是不是同一份。
    @discardableResult public func verifyPackage(at app: URL) throws(UpdateError) -> Data {
        guard (try? FileManager.default.attributesOfItem(atPath: app.path))?[.type] as? FileAttributeType == .typeDirectory else { throw .wrongPackage }
        // 直接读文件：`Bundle` 会缓存，看不出中途换过。
        guard let bytes = try? Data(contentsOf: app.appending(path: "Contents/Info.plist")), let info = try? PropertyListSerialization.propertyList(from: bytes, format: nil) as? [String: Any],
              info["CFBundleIdentifier"] as? String == Self.bundleIdentifier, info["CFBundleShortVersionString"] as? String == version.description,
              info["CFBundleVersion"] as? String == String(build) else { throw .wrongPackage }
        guard let kinds = CFBundleCopyExecutableArchitecturesForURL(app as CFURL) as? [Int], kinds.contains(NSBundleExecutableArchitectureARM64) else { throw .wrongPackage }
        // ad hoc 签名证明不了是谁做的，但能证明包里没有缺、改、多出文件。
        var code: SecStaticCode?, requirement: SecRequirement?, facts: CFDictionary?
        let flags = SecCSFlags(rawValue: kSecCSStrictValidate | kSecCSCheckAllArchitectures | kSecCSCheckNestedCode | kSecCSRestrictSymlinks)
        guard SecStaticCodeCreateWithPath(app as CFURL, [], &code) == errSecSuccess, let code,
              SecRequirementCreateWithString("identifier \"\(Self.bundleIdentifier)\"" as CFString, [], &requirement) == errSecSuccess,
              SecStaticCodeCheckValidity(code, flags, requirement) == errSecSuccess,
              SecCodeCopySigningInformation(code, [], &facts) == errSecSuccess, let hash = (facts as? [CFString: Any])?[kSecCodeInfoUnique] as? Data else { throw .brokenCode }
        return hash
    }
}
