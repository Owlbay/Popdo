import Contracts
import Foundation
import SearchCommon

/// 问系统索引的一次查询。
public struct SpotlightSearch: Sendable, Equatable {
    /// 只查这些目录，绝对路径。
    public var scopes: [String]
    public var words: [String]
    /// 不带点。
    public var extensions: [String]
    /// true 查正文，false 查名称。
    public var inContents: Bool
    public var onlyFolders: Bool
    public var types: [FileType] = [], periods: [FilePeriod] = [], sizes: [FileSize] = []
    /// 名称与其中一个相同的，不管别的条件都要。
    public var literals: [String] = []
}
extension SpotlightSearch {
    /// 照一次查询写全条件。给回来的只会多不会少，多的由 `FileFilter` 去掉。
    init(_ query: FileQuery, scopes: [String], inContents: Bool) {
        self.init(scopes: scopes, words: query.words, extensions: query.extensions, inContents: inContents, onlyFolders: query.onlyFolders,
                  types: query.types, periods: query.periods, sizes: query.sizes, literals: query.literals)
    }
}
public struct SpotlightFile: Sendable, Equatable {
    public var path: String
    public var kind: FileHit.Kind
    public var modified: Date?
    public var size: Int64?
    public init(path: String, kind: FileHit.Kind = .file, modified: Date? = nil, size: Int64? = nil) {
        self.path = path; self.kind = kind; self.modified = modified; self.size = size
    }
}
/// 系统的文件索引。只查它建好的，不列任何目录。
public protocol Spotlight: Sendable {
    /// 这个目录有没有系统索引。在后台调用。关着的时候查询照样「成功、0 条」，不先问就会把查不了说成没有。
    func isIndexed(_ folder: String) -> Bool
    /// 分批给出，每批只含新的；流结束就是查完了。不再读这个流就停止查询。
    func find(_ search: SpotlightSearch) -> AsyncThrowingStream<[SpotlightFile], any Error>
}
extension Capability where Service == any Spotlight { public static var spotlight: Self { Self("search.spotlight") } }

/// 看一眼某条路径。后两个只为认内置规则的标志，平时不列目录、不读内容。
public protocol FileDisk: Sendable {
    func look(_ path: String) -> FileLook
    /// 普通文件开头的几个字节，读法见 `FileHead`。
    func head(_ path: String, _ count: Int) -> Data?
    /// 只列一层的名称；列不全是 nil。
    func names(in folder: String) -> [String]?
}
public enum FileLook: Sendable, Equatable {
    case missing
    /// 还在不在都看不到，如所在目录没有权限。
    case unknown
    case found(FileFacts)
}
public struct FileFacts: Sendable, Equatable {
    public var kind: FileHit.Kind
    /// 带隐藏标志。
    public var isHidden: Bool
    public var isReadable: Bool
    public var modified: Date?
    /// 云端没下载的：看里面一眼就会触发下载。
    public var isPlaceholder: Bool
    public init(kind: FileHit.Kind, isHidden: Bool = false, isReadable: Bool = true, modified: Date? = nil, isPlaceholder: Bool = false) {
        self.kind = kind; self.isHidden = isHidden; self.isReadable = isReadable; self.modified = modified; self.isPlaceholder = isPlaceholder
    }
}
extension Capability where Service == any FileDisk { public static var fileDisk: Self { Self("search.fileDisk") } }
