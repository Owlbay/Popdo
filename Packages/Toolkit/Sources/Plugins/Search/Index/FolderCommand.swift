import Contracts
import Foundation
import SearchCommon

extension FolderCommand {
    private static func absolute(_ value: String?) -> String? {
        guard var value, value.utf8.count <= 16_384, !value.utf8.contains(0) else { return nil }
        if value.hasPrefix("~/") { value = URL.homeDirectory.path + value.dropFirst() }
        guard value.hasPrefix("/"), !value.split(separator: "/").contains(where: { $0 == "." || $0 == ".." }) else { return nil }
        while value.count > 1, value.hasSuffix("/") { value.removeLast() }
        return value
    }

    /// 只接收可进入的本地目录。整个卷或整个个人文件夹仍让用户在设置页选择。
    @concurrent private static func locate(_ path: String) async -> RootRecord? {
        let volumes = SystemVolumes()
        guard let folder = await RootRecord.locate(path, volumes), !folder.relative.isEmpty,
              folder.path != URL.homeDirectory.path, !URL.homeDirectory.path.hasPrefix(folder.path + "/"), volumes.find(folder.volume)?.isLocal == true,
              SystemPlacesDisk().leadsToFolder(folder.path), SystemFileTree().canEnter(folder.path) else { return nil }
        return folder
    }

    @MainActor func apply(to context: SettingsContext) async -> Reply {
        guard context.isEnabled else { return Reply(error: "files_off") }
        guard !action.needsConfirmation || confirm else { return Reply(error: "confirmation_required") }
        let path = Self.absolute(path)
        guard action == .status || path != nil else { return Reply(error: "invalid_path") }
        let destination: RootRecord?
        if action == .add || action == .relink || action == .exclude {
            guard let target = Self.absolute(action == .relink ? newPath : path),
                  let folder = await Self.locate(target) else { return Reply(error: "invalid_folder") }
            destination = folder
        } else { destination = nil }

        // 识别磁盘位置可能耗时。回到主线程后才读最新偏好，读不出来绝不拿默认值覆盖。
        guard !Task.isCancelled, context.isEnabled else { return Reply(error: "cancelled") }
        let old: FilesSettings
        do { old = try context.preferences.load(FilesSettings.self) { _, _ in throw ActionError.stale } ?? FilesSettings() }
        catch { return Reply(error: "settings_unavailable") }
        let index = (context.liveInstance() as? any FileIndexHolder)?.fileIndex
        let rows = index?.roots ?? []
        if action == .status {
            guard index != nil || old.roots.isEmpty else { return Reply(error: "index_idle") }
            return Reply.status(old.roots, rows: rows, live: true)
        }
        func current(_ root: RootRecord) -> String { rows.first { $0.id == root.id }?.path ?? root.path }
        var settings = old
        let id: UUID?
        if let destination, action != .exclude, old.excludedFolders.contains(where: {
            let name = destination.path.lowercased(), excluded = $0.lowercased()
            return name == excluded || name.hasPrefix(excluded + "/")
        }) { return Reply(error: "folder_excluded") }

        if action == .exclude || action == .unexclude {
            guard let target = destination?.path ?? path else { return Reply(error: "invalid_path") }
            id = nil
            let value = target.lowercased()
            if action == .exclude {
                let bases = old.roots.map { current($0).lowercased() }
                guard !bases.contains(where: { $0 == value || $0.hasPrefix(value + "/") }) else { return Reply(error: "root_conflict") }
                guard bases.contains(where: { value.hasPrefix($0 == "/" ? "/" : $0 + "/") }) else { return Reply(error: "outside_roots") }
                if !old.excludedFolders.contains(where: { $0.lowercased() == value }) { settings.excludes.append(.path(target)) }
            } else {
                settings.excludes.removeAll { if case .path(let item) = $0 { item.lowercased() == value } else { false } }
            }
        } else if action == .add, let destination {
            if let existing = old.roots.first(where: { $0.isSame(as: destination, at: current($0)) }) {
                return Reply(path: current(existing), id: existing.id, changed: false)
            }
            id = destination.id
            settings.roots.append(destination)
        } else {
            let matches = old.roots.indices.filter { current(old.roots[$0]) == path }
            guard matches.count == 1, let i = matches.first else { return Reply(error: matches.isEmpty ? "root_not_found" : "ambiguous_root") }
            let root = old.roots[i]
            id = root.id
            switch action {
            case .remove: settings.roots.remove(at: i)
            case .pause, .resume: settings.roots[i].isPaused = action == .pause
            case .relink:
                guard var destination else { return Reply(error: "invalid_folder") }
                if old.roots.contains(where: { $0.id != root.id && $0.isSame(as: destination, at: current($0)) }) {
                    return Reply(error: "already_indexed")
                }
                destination.id = root.id
                destination.isPaused = root.isPaused
                settings.roots[i] = destination
            case .refresh, .rebuild:
                // 新版本索引的普通「重建」会清空整库。只在同一主线程回合里检查并提交单个目录。
                guard let index, let row = rows.first(where: { $0.id == root.id }) else { return Reply(error: "index_idle") }
                guard !root.isPaused, !row.display.hidesResults, row.display != .newer else { return Reply(error: "root_unavailable") }
                if action == .refresh { index.refresh(root.id) } else { index.rebuild(root.id) }
                return Reply(path: path, id: root.id, queued: true)
            case .add, .status, .exclude, .unexclude: return Reply(error: "invalid_arguments")
            }
        }
        if settings != old {
            do { try context.preferences.save(settings) } catch { return Reply(error: "settings_not_saved") }
            do { try await context.perform("search.files.sync") } catch { return Reply(error: "saved_sync_failed") }
        }
        return Reply(path: destination?.path ?? path, id: id, changed: settings != old)
    }
}
