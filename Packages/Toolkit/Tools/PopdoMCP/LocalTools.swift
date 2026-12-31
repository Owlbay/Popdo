import Contracts
import Foundation
import PluginRuntime
import SearchCommon
import SearchFiles
import SearchIndex

typealias Object = [String: Any]

struct ToolFailure: Error {
    let code: String, message: String
    init(_ code: String, _ message: String) { self.code = code; self.message = message }
    var details: Object { ["code": code, "message": message] }
}

/// 每次调用重读偏好，长期运行的 stdio 进程也能跟上 Popdo 的目录和开关。
@MainActor struct LocalTools {
    private struct Modes: Decodable { var order: [String]?, on: [String]? }
    private struct Switches: Decodable { var enabled: [String], known: [String] }
    private let settings: FilesSettings, folder: URL, controlKey: URL, modes: [String]
    private let filesOn: Bool, ocrOn: Bool

    init(defaults: UserDefaults, data: URL) throws {
        let vault = PreferenceVault(defaults: defaults)
        let search = vault.preferences("search.files", version: 1)
        let choice = vault.preferences("host.search.modes", version: 1)
        let switches = vault.preferences("host.switches", version: 1)
        let components = try switches.load(Switches.self) { _, _ in throw ActionError.stale }
        func enabled(_ name: String) -> Bool {
            guard let components, components.known.contains(name) else { return true }
            return components.enabled.contains(name)
        }
        filesOn = enabled("search.files")
        ocrOn = enabled("ocr.text")
        settings = try search.load(FilesSettings.self) { _, _ in throw ActionError.stale } ?? FilesSettings()
        let prefs = try choice.load(Modes.self) { _, _ in throw ActionError.stale }
        let options = ["apps", "files", "folders", "commands", "all"]
        let on = Set(prefs?.on ?? ["apps", "files"]).intersection(options)
        var seen = Set<String>()
        let active = ((prefs?.order ?? []) + options).filter { name in
            guard (on.isEmpty ? ["apps", "files"].contains(name) : on.contains(name)), seen.insert(name).inserted else { return false }
            return name == "apps" ? enabled("search.apps") : (name == "folders" || name == "files") ? enabled("search.files") : true
        }
        modes = active.isEmpty ? ["all"] : active
        controlKey = data.deletingLastPathComponent().appending(path: "Agent/folders")
        folder = data.appending(path: "search.files/cache", directoryHint: .isDirectory)
    }

    static func live() throws -> LocalTools {
        let domain = "local.popdo.app"
        guard let defaults = UserDefaults(suiteName: domain) else { throw ToolFailure("settings_unavailable", "Cannot read Popdo preferences.") }
        let data = URL.applicationSupportDirectory.appending(path: domain + "/Data", directoryHint: .isDirectory)
        return try LocalTools(defaults: defaults, data: data)
    }

    private func index(root: String? = nil) throws -> ReadOnlyIndex {
        guard filesOn else { throw ToolFailure("files_off", "File search is turned off in Popdo.") }
        var records = settings.roots
        if let root {
            let volumes = SystemVolumes()
            records = records.filter {
                let current = volumes.find($0.volume)?.path(of: $0.relative) ?? $0.path
                return current == root
            }
            guard !records.isEmpty else { throw ToolFailure("root_not_found", "Use an exact root path returned by index_status.") }
        }
        do { return try ReadOnlyIndex(folder: folder, records: records, excluding: settings.excludedFolders) }
        catch { throw ToolFailure("index_unavailable", "Popdo's index is missing or incompatible. Check Search → Folders in Popdo.") }
    }

    /// 通信不通时只读旧快照。写请求绝不降级成从另一个进程改偏好或数据库。
    private func folders(_ action: FolderCommand.Action, _ args: Object) async throws -> Object {
        guard filesOn else { throw ToolFailure("files_off", "File search is turned off in Popdo.") }
        let command = FolderCommand(action, path: args["path"] as? String, newPath: args["newPath"] as? String, confirm: args["confirm"] as? Bool ?? false)
        let live = try await command.send(key: controlKey)
        let reply: FolderCommand.Reply
        if action == .status, live == nil || live?.error == "index_idle" || live?.error == "request_timeout" || live?.error == "expired" {
            let rows = (try? index().roots) ?? []
            reply = .status(settings.roots, rows: rows, live: live != nil)
        } else if let live {
            reply = live
        } else {
            throw ToolFailure("management_unavailable", "Install Popdo MCP with --manage-folders and start the matching Popdo app. No changes were made.")
        }
        guard let data = try JSONSerialization.jsonObject(with: JSONEncoder().encode(reply)) as? Object else {
            throw ToolFailure("invalid_reply", "Could not read Popdo's response. Check index_status before retrying.")
        }
        if let code = reply.error {
            let detail = switch code {
            case "invalid_folder": "Choose an accessible local directory. Use Popdo Settings for whole volumes or the entire home directory."
            case "root_not_found", "ambiguous_root", "invalid_path": "Use an exact, unique path returned by index_status."
            case "outside_roots": "Exclude a subfolder of an indexed folder. List them with index_status."
            case "root_conflict": "This folder is or contains a separately indexed root. No roots or rules were changed."
            case "folder_excluded": "The destination is inside an excluded folder. Check get_search_settings before changing the scope."
            case "already_indexed": "The destination is already indexed. Both existing entries were kept."
            case "root_unavailable", "index_idle": "Check index_status. The index must be active, accessible, unpaused and compatible."
            case "saved_sync_failed": "Preferences were saved but Popdo could not apply them. Check index_status and restart Popdo."
            case "user_declined": "The user declined this in Popdo. No changes were made. Do not retry unless the user asks."
            case "approval_timeout": "The user did not answer Popdo's prompt in time. No changes were made. Ask the user before retrying."
            case "changed_while_asking": "The folder or settings changed while Popdo was asking. No changes were made. Check index_status before retrying."
            case "expired": "Popdo was busy, possibly waiting for the user to answer another prompt. No changes were made. Retry later."
            case "request_timeout": "Popdo did not reply in time. The change may already have been applied, or may still be applied. Check index_status and get_search_settings before retrying."
            default: "Popdo could not apply this operation. Check folder settings and file search availability."
            }
            throw ToolFailure(code, detail)
        }
        return data
    }

    func run(_ name: String, _ args: Object) async throws -> Object {
        if let action = FolderCommand.Action(rawValue: name) { return try await folders(action, args) }
        switch name {
        case "get_search_settings":
            return ["modes": modes, "defaultMode": modes.first ?? "all", "filesEnabled": filesOn,
                    "searchContents": settings.searchesContent,
                    "frequentFirst": settings.opens.isOn,
                    "excluded": settings.excludes.map(\.title), "excludedFolders": settings.excludedFolders, "rootCount": settings.roots.count,
                    "ocrEnabled": ocrOn, "agentScope": "local_index_only"]
        case "search_files":
            guard let text = args["query"] as? String else { throw ToolFailure("invalid_query", "Supply a non-empty filename query.") }
            var query = FileQuery.parse(text)
            guard query.isSearchable, query.place == nil else { throw ToolFailure("invalid_query", "Search by name or relative path. Use root to select a configured folder.") }
            let limit = args["limit"] as? Int ?? 20
            if args["kind"] as? String == "folder" { query.category = .folders }
            if args["kind"] as? String == "file" { query.category = .files }
            let index = try index(root: args["root"] as? String)
            guard !index.roots.isEmpty else { throw ToolFailure("no_roots", "Use add_index_folder with user approval or add a folder in Popdo → Search → Folders.") }
            guard index.roots.contains(where: { !$0.display.hidesResults }) else {
                throw ToolFailure("no_accessible_roots", "No accessible local roots. Check index_status and folder permissions.")
            }
            let result = try await index.search(query, limit: 200)
            try Task.checkCancellation()
            let hits = rankedIndexHits(result.hits, query: query, settings: settings)
            let matches: [Object] = hits.prefix(limit).map { hit in
                var row: Object = ["path": hit.path, "kind": String(describing: hit.kind), "cloudPlaceholder": hit.isRemote]
                if let date = hit.modified { row["modifiedAt"] = date.ISO8601Format() }
                if let size = hit.size { row["bytes"] = size }
                return row
            }
            return ["source": "local_index", "matches": matches, "returned": matches.count,
                    "truncated": result.truncated || hits.count > limit, "partial": index.roots.contains { $0.display != .current }]
        case "ocr_image":
            guard ocrOn else { throw ToolFailure("ocr_off", "OCR is turned off in Popdo.") }
            guard let path = args["path"] as? String else { throw ToolFailure("invalid_path", "Specify an absolute image path.") }
            return try await imageText(path: path, index: index(), paragraphs: args["layout"] as? String == "paragraphs")
        default: throw ToolFailure("unknown_tool", "Unknown tool.")
        }
    }
}
