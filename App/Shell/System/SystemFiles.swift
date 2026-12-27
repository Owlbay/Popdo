import AppKit
import AppWords
import Contracts
import QuickLookUI
import UniformTypeIdentifiers

/// 文件面板、默认应用、访达与预览。测试换成只记录的替身。
@MainActor protocol FileDesk: AnyObject {
    /// 返回 nil 即取消；Task 被取消时收起面板，也返回 nil。
    func pick(_ request: FilePick) async -> URL?
    func place(_ suggestedName: String, type: UTType?) async -> URL?
    func open(_ file: URL) async throws
    func reveal(_ files: [URL])
    /// 返回关掉它的闭包。`onClose` 不论怎么关的都叫一次。
    func preview(_ file: URL, onClose: @escaping @MainActor () -> Void) -> @MainActor () -> Void
}

/// 能力 `.files`。全应用一份：预览同时只有一个，后开的换掉先开的。
@MainActor final class SystemFiles {
    private let desk: any FileDesk
    private var previewing: (id: UUID, close: @MainActor () -> Void, revoked: Subscription)?
    init(desk: any FileDesk) { self.desk = desk }

    func service(for owner: Owner) -> any FileAccess { Door(center: self, owner: owner) }

    private func pick(_ request: FilePick, _ owner: Owner) async throws(ActionError) -> FileRef {
        try owner.checkActive()
        let url = await owner.untilRevoked { [desk] in await desk.pick(request) }
        guard let url, owner.isActive, !Task.isCancelled else { throw .cancelled }
        return FileRef(url, grant: .openPanel)
    }
    private func save(_ suggestedName: String, _ type: String, _ owner: Owner, _ onChosen: @MainActor () -> Void,
                      _ write: @escaping @Sendable (URL) async throws -> Void) async throws(ActionError) -> FileRef {
        try owner.checkActive()
        let url = await owner.untilRevoked { [desk] in await desk.place(suggestedName, type: UTType(type)) }
        guard let url, owner.isActive, !Task.isCancelled else { throw .cancelled }
        onChosen()
        // 与 `SystemImageFiles` 同一写法：临时文件放在同一个文件夹里，才一定同卷、能一步替换；替换放在 commit 里，取消或停用都在它之前判定。
        let partial = url.deletingLastPathComponent().appending(path: ".Popdo-\(UUID().uuidString).partial")
        defer { try? FileManager.default.removeItem(at: partial) }
        return try await owner.run(tr("保存文件"), work: {
            do {
                try Task.checkCancellation()
                try await write(partial)
            } catch { throw Self.explain(error) }
        }, commit: { () -> Result<FileRef, ActionError> in
            guard rename(partial.path, url.path) == 0 else { return .failure(Self.explain(POSIXError(.init(rawValue: errno) ?? .EIO))) }
            return .success(FileRef(url, grant: .ownExport))
        }).get()
    }
    nonisolated static func explain(_ error: any Error) -> ActionError {
        if let error = error as? ActionError { return error }
        if error is CancellationError { return .cancelled }
        // 写文件的是组件给的闭包，媒体框架会把真正的原因包在里层。
        let chain = sequence(first: error as NSError) { $0.userInfo[NSUnderlyingErrorKey] as? NSError }.prefix(5)
        func has(_ domain: String, _ codes: Int...) -> Bool { chain.contains { $0.domain == domain && codes.contains($0.code) } }
        if has(NSPOSIXErrorDomain, Int(ENOSPC), Int(EDQUOT)) || has(NSCocoaErrorDomain, CocoaError.fileWriteOutOfSpace.rawValue) { return .failed(.diskFull, tr("磁盘空间不足，没有保存")) }
        // 只有写不进这个文件夹才叫人换一个。闭包也会读别的文件（如录屏的临时文件），读不到时里层同样可能是 EACCES，换到哪里都没用。
        let isReading = chain.contains { $0.domain == NSCocoaErrorDomain && (CocoaError.fileReadUnknown.rawValue..<CocoaError.fileWriteUnknown.rawValue).contains($0.code) }
        let isPlace = has(NSPOSIXErrorDomain, Int(EACCES), Int(EPERM), Int(EROFS))
            || has(NSCocoaErrorDomain, CocoaError.fileWriteUnknown.rawValue, CocoaError.fileWriteNoPermission.rawValue, CocoaError.fileWriteInvalidFileName.rawValue, CocoaError.fileWriteVolumeReadOnly.rawValue)
        return .failed(.file, isPlace && !isReading ? tr("存不到这里，换个文件夹") : tr("没有存成"))
    }

    private func open(_ file: URL, _ owner: Owner) async throws(ActionError) {
        try owner.checkActive()
        guard FileManager.default.fileExists(atPath: file.path) else { throw .failed(.file, tr("文件不在原处了")) }
        do { try await desk.open(file) } catch { throw .failed(.file, tr("打不开「\(file.lastPathComponent)」")) }
    }
    private func reveal(_ files: [URL], _ owner: Owner) { if owner.isActive, !files.isEmpty { desk.reveal(files) } }
    private func preview(_ file: URL, _ owner: Owner) {
        guard owner.isActive else { return }
        let earlier = previewing, id = UUID()
        let close = desk.preview(file) { [weak self] in if self?.previewing?.id == id { self?.previewing = nil } }
        previewing = (id, close, owner.onRevoke(close))
        // 先开新的再关旧的：倒过来中间会没有窗口，焦点当场交还原应用，新窗又把前台抢回来，之后也不知道该还给谁了。
        earlier?.close()
    }

    private final class Door: FileAccess {
        let center: SystemFiles, owner: Owner
        init(center: SystemFiles, owner: Owner) { self.center = center; self.owner = owner }
        func pick(_ request: FilePick) async throws(ActionError) -> FileRef { try await center.pick(request, owner) }
        func save(suggestedName: String, type: String, onChosen: @escaping @MainActor () -> Void,
                  write: @escaping @Sendable (URL) async throws -> Void) async throws(ActionError) -> FileRef {
            try await center.save(suggestedName, type, owner, onChosen, write)
        }
        func open(_ file: URL) async throws(ActionError) { try await center.open(file, owner) }
        func reveal(_ files: [URL]) { center.reveal(files, owner) }
        func preview(_ file: URL) { center.preview(file, owner) }
    }
}

/// 系统的面板、访达与 Quick Look。
@MainActor final class SystemFileDesk: FileDesk {
    private let focus: FocusKeeper
    init(focus: FocusKeeper) { self.focus = focus }

    func pick(_ request: FilePick) async -> URL? { await Prompt.show(Self.openPanel(request), focus: focus) }
    static func openPanel(_ request: FilePick) -> NSOpenPanel {
        let panel = NSOpenPanel()
        panel.message = request.message ?? ""
        switch request.kind {
        case .file(let types): panel.allowedContentTypes = types.compactMap { UTType($0) }
        case .folder: panel.canChooseFiles = false; panel.canChooseDirectories = true
        case .application:
            panel.allowedContentTypes = [.application]
            panel.directoryURL = FileManager.default.urls(for: .applicationDirectory, in: .localDomainMask).first
        }
        return panel
    }
    func place(_ suggestedName: String, type: UTType?) async -> URL? { await Prompt.show(Self.savePanel(suggestedName, type: type), focus: focus) }
    static func savePanel(_ suggestedName: String, type: UTType?) -> NSSavePanel {
        let panel = NSSavePanel()
        if let type { panel.allowedContentTypes = [type] }
        panel.nameFieldStringValue = suggestedName
        panel.canCreateDirectories = true
        return panel
    }

    /// 打开与定位都是把用户带去别的应用，动作随后结束时不能再把焦点抢回来。
    func open(_ file: URL) async throws {
        let hold = focus.hold()
        do { _ = try await NSWorkspace.shared.open(file, configuration: .init()) } catch { hold.end(); throw error }
        hold.end(returning: false)
    }
    func reveal(_ files: [URL]) {
        let hold = focus.hold()
        NSWorkspace.shared.activateFileViewerSelecting(files)
        hold.end(returning: false)
    }

    func preview(_ file: URL, onClose: @escaping @MainActor () -> Void) -> @MainActor () -> Void {
        let window = PreviewWindow(file), hold = focus.hold(window)
        window.onClose = { hold.end(); onClose() }
        window.center()
        NSApp.comeForward()
        window.makeKeyAndOrderFront(nil)
        return { [weak window] in window?.close() }
    }
}

/// Quick Look 预览。不用系统共用的 `QLPreviewPanel`：它只认当前窗口响应链里的控制者，菜单栏应用常常没有窗口，设置页里的输入框还会把它接管过去。
final class PreviewWindow: NSWindow {
    var onClose: () -> Void = {}
    private let content: QLPreviewView?
    private var isClosed = false

    init(_ file: URL) {
        let size = CGSize(width: 800, height: 600)
        content = QLPreviewView(frame: CGRect(origin: .zero, size: size), style: .normal)
        super.init(contentRect: CGRect(origin: .zero, size: size), styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: true)
        isReleasedWhenClosed = false
        title = file.lastPathComponent; representedURL = file
        minSize = CGSize(width: 320, height: 240)
        content?.shouldCloseWithWindow = false   // 由 `close()` 自己收，关两次会出错
        content?.previewItem = file as NSURL
        contentView = content
    }
    /// 与系统的 Quick Look 一样，空格和 Esc 都是关闭。预览自己会用空格翻页，所以在分发之前拦下。
    override func sendEvent(_ event: NSEvent) {
        let isPlain = event.modifierFlags.isDisjoint(with: [.command, .option, .control, .shift])
        if event.type == .keyDown, isPlain, [49, 53].contains(event.keyCode) { close() } else { super.sendEvent(event) }
    }
    override func close() {
        if isClosed { return }
        isClosed = true
        super.close()
        content?.close()
        contentView = nil
        onClose()
        onClose = {}
    }
}
