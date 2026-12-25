import UniformTypeIdentifiers

/// 种类的补充清单（决策 16）。系统和装着的应用归不进任何一类的后缀才查它：没装对应应用的电脑上，`.go`、`.mkv`、`.rar` 都没有登记。
extension FileType {
    /// 一个后缀只写在一类里，全小写，不带点。
    /// 一看就有歧义的不收：`v d r m el lock mts exs`。`mts` 是摄像机的影片也是 TypeScript，`exs` 是采样器也是 Elixir。
    var extras: [String] {
        let list = switch self {
        case .image: "sketch fig xcf"
        case .movie: "mkv vob asf"
        case .audio: "ape alac dsf dff mka"
        case .document: "rst tex adoc org mobi azw3 djvu wps et dps caj"
        case .archive: "rar zst lz4 lzma br arj lzh apk ipa deb rpm"
        case .code: """
            go rs kt kts scala groovy gradle dart lua jl ex erl hs ml mli clj cljs vue svelte astro cs fsx vb jsx cjs pyi coffee zig nim sol asm wgsl
            fish ps1 bat cmd cmake nix tf hcl graphql gql thrift scss sass less styl
            jsonc json5 conf cnf env properties editorconfig ipynb
            """
        }
        return list.split(whereSeparator: \.isWhitespace).map(String.init)
    }
    static let listed = Dictionary(allCases.flatMap { type in type.extras.map { ($0, type) } }, uniquingKeysWith: { first, _ in first })
    /// 没登记的后缀，系统索引也记一个固定的编号（`dyn.…`），与这里现取的相同；装了登记它的应用以后就换成登记的，所以不写死。
    static let extraIdentifiers = Dictionary(uniqueKeysWithValues: allCases.map { type in (type, type.extras.compactMap { UTType(filenameExtension: $0)?.identifier }) })
}
