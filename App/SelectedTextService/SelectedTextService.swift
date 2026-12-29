import AppKit
import AppWords
import Contracts
import ImageIO
import UniformTypeIdentifiers

/// 系统「服务」菜单的处理者。做哪个动作只由菜单项对应的方法定，选中的内容与 `userData` 都不参与（CTL-08）。
/// 传来的是系统专为这一次备好的粘贴板，通用剪贴板既不读也不写。
@MainActor final class SelectedTextService: NSObject {
    private weak var center: (any CommandCenter)?
    private let notice: (ActionID, ActionError) -> Void, search: (_ place: SearchToken, _ isOnlyFirst: Bool) -> Void, open: (_ file: FileRef, _ token: SearchToken?) -> Void, files: Files

    /// 处理访达交来的文件要用的几样。测试各换各的。
    struct Files {
        /// 看一眼这个文件，返回不能交的原因。
        var look: @Sendable (URL, UTType) async -> ActionError? = ServiceFile.look
        var images: () -> (any ImageFiles)? = { nil }
        /// 应用正在退出：没做完的到此为止，也不提示。
        var isQuitting: () -> Bool = { false }
    }

    /// `NSApp` 会一直留着处理者，所以这里和闭包里都不要强引用装配。
    /// - Parameter search: 打开搜索并停在这个文件夹里。选了几个只用第一个时 `isOnlyFirst` 为真，要告诉用户。
    /// - Parameter open: 打开面板，只看这一个文件。没有来源能按标签答它时 `token` 是 nil。
    /// - Parameter notice: 提示为什么没做成。
    init(center: any CommandCenter, search: @escaping (_ place: SearchToken, _ isOnlyFirst: Bool) -> Void = { _, _ in }, open: @escaping (_ file: FileRef, _ token: SearchToken?) -> Void = { _, _ in },
         files: Files = Files(), notice: @escaping (ActionID, ActionError) -> Void) {
        self.center = center; self.search = search; self.open = open; self.files = files; self.notice = notice
    }

    @objc func translateSelection(_ pboard: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString>) {
        handle("translate.text") { pboard.string(forType: .string) }
    }
    @objc func pinSelection(_ pboard: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString>) {
        handle("capture.pin.pin") { pboard.string(forType: .string) }
    }
    /// 访达里选中的文件夹。来源关着时连选了哪个都不看。
    @objc func searchFolder(_ pboard: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString>) {
        guard let center else { return }
        do throws(ActionError) {
            _ = try ExternalEntry.folderSource(in: center)
            // 文件夹和文件混着选时，菜单项也可能出现，所以这里再按 Info.plist 的同一个类型挑一遍。
            let folders = pboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true, .urlReadingContentsConformToTypes: ["public.folder"]]) as? [NSURL] ?? []
            guard let folder = folders.first?.filePathURL else { return }   // 可能是按编号写的地址，要换成路径
            search(try ExternalEntry.place(of: folder.standardizedFileURL, in: center), folders.count > 1)
        } catch { notice("host.search", error) }
    }

    /// 访达里选中的一个文件：打开面板只看它。读不读得了、下载了没有，都由面板那一行写，这里不看。
    @objc func handleFile(_ pboard: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString>) {
        guard let center else { return }
        do throws(ActionError) {
            guard let item = try onlyFile(in: pboard) else { return }
            let file = try address(of: item)
            open(file, ExternalEntry.token(for: file.url, in: center))
        } catch { notice("host.search", error) }
    }
    /// 选中的那一个。没有文件的是 nil，文字里写的路径不算；选了几个的不做。
    private func onlyFile(in pboard: NSPasteboard) throws(ActionError) -> NSPasteboardItem? {
        let items = (pboard.pasteboardItems ?? []).filter { $0.types.contains(.fileURL) }
        guard items.count <= 1 else { throw .failed(.file, tr("一次只能处理一个")) }
        return items.first
    }
    /// 粘贴板只在这次调用里有效，地址要当场取完。可能是按编号写的，要换成路径；换不成就是文件已经不在。
    private func address(of item: NSPasteboardItem) throws(ActionError) -> FileRef {
        guard let address = item.string(forType: .fileURL).flatMap(NSURL.init(string:)), address.isFileURL, let path = address.filePathURL else { throw ServiceFile.unreadable(nil) }
        return FileRef(path.standardizedFileURL, grant: .service)
    }

    // MARK: 访达里选中的一个图片或视频，直接交给那个功能

    @objc func editImage(_ pboard: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString>) { hand(pboard, .image, to: "capture.editor.open") }
    @objc func readImageText(_ pboard: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString>) { hand(pboard, .image, to: "ocr.text.recognize") }
    @objc func pinImage(_ pboard: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString>) { hand(pboard, .image, to: "capture.pin.pin") }
    @objc func convertVideo(_ pboard: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString>) { hand(pboard, .movie, to: "record.gif.convert") }

    /// 次序不能变：数个数、问能不能用、看文件、交。功能关着时连地址都不取。
    /// - Parameter type: 菜单项在 Info.plist 里写的那一类。
    private func hand(_ pboard: NSPasteboard, _ type: UTType, to action: ActionID) {
        guard let center else { return }
        do throws(ActionError) {
            guard let item = try onlyFile(in: pboard) else { return }
            let kind = ExternalEntry.kind(isVideo: type == .movie, for: center.catalog.action(action))
            if let error = center.availability(of: action, kind: kind, from: .service) { throw error }
            let file = try address(of: item)
            Task { await deliver(file, type, as: kind, to: action, in: center) }
        } catch { notice(action, error) }
    }
    private func deliver(_ file: FileRef, _ type: UTType, as kind: Content.Kind, to action: ActionID, in center: any CommandCenter) async {
        var failure = await files.look(file.url, type), input = Content.empty
        defer { input.release() }   // 交成了，接收方已经另记一份
        // 功能可能刚被关掉，那就不再读，也按关掉说。
        failure = center.availability(of: action, kind: kind, from: .service) ?? failure
        if failure == nil, !files.isQuitting() {
            do throws(ActionError) { input = try await ExternalEntry.input(file, as: kind, images: files.images) } catch {
                failure = center.availability(of: action, kind: kind, from: .service) ?? ServiceFile.explain(error, file.url)
            }
        }
        if files.isQuitting() { return }
        if let failure { if failure != .cancelled { notice(action, failure) }; return }
        _ = try? center.start(Invocation(action: action, source: .service, input: input))   // 读图期间关掉的在这里拒绝；失败由 onFailure 统一提示
    }

    // MARK: 选中的文字

    /// - Parameter read: 只在动作可用时才调用，至多一次。菜单项不能随开关隐藏，关着时因此连选中的文字都不看。
    func handle(_ action: ActionID, read: () -> String?) {
        guard let center else { return }
        if let error = center.availability(of: action, kind: .text, from: .service) { return notice(action, error) }
        guard let text = read(), text.contains(where: { !$0.isWhitespace }) else { return }
        _ = try? center.start(Invocation(action: action, source: .service, input: .text(text)))   // 失败由 onFailure 统一提示
    }
}

/// 交出去之前看一眼用户选中的那一个文件：只看属性与图片头，不看它所在的文件夹（QCK-05）。
enum ServiceFile {
    /// - Parameter type: 菜单项收的那一类。
    /// - Parameter facts: 取文件属性，取不到是 nil。没下载的文件造不出来，测试换掉这一步。
    @concurrent static func look(_ url: URL, _ type: UTType, facts: @Sendable (String) -> stat?) async -> ActionError? {
        let name = url.lastPathComponent
        guard let info = facts(url.path) else { return unreadable(name) }
        // 要先问这个：再往下看一眼就会触发下载。
        if isRemote(info) { return .failed(.file, tr("「\(name)」还没下载")) }
        guard access(url.path, R_OK) == 0, let found = try? url.resourceValues(forKeys: [.contentTypeKey]).contentType, found.conforms(to: type) else { return unreadable(name) }
        // 影片的内容由动图自己打开时看：会联网的那套接口只许录制那边用。
        guard type != .image || CGImageSourceCreateWithURL(url as CFURL, nil).flatMap({ CGImageSourceCopyPropertiesAtIndex($0, 0, nil) }) != nil else { return unreadable(name) }
        return nil
    }
    static func look(_ url: URL, _ type: UTType) async -> ActionError? {
        await look(url, type, facts: facts)
    }
    @Sendable static func facts(_ path: String) -> stat? { var info = stat(); return stat(path, &info) == 0 ? info : nil }
    /// 内容还在云端，没下载。
    static func isRemote(_ info: stat) -> Bool { info.st_flags & UInt32(SF_DATALESS) != 0 }
    /// 不知道文件名时给 nil。
    static func unreadable(_ name: String?) -> ActionError { .failed(.file, IntakeFailure.unreadable(name).text) }
    /// 读图片时才发现的，与看一眼就知道的说法相同。
    static func explain(_ error: ActionError, _ url: URL) -> ActionError {
        switch error { case .failed(.file, _), .failed(.image, _): unreadable(url.lastPathComponent); default: error }
    }
}
