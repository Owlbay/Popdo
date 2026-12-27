# T18 种类的补充清单

指派：opus　　依赖：T09

背景：`种类:代码` 只认系统登记过的文件类型。没装对应应用的电脑上，`.go`、`.rs`、`.kt`、`.vue`、`.mkv`、`.rar` 都归不进任何一类，按种类筛选时会漏掉。规格第 3 节与决策 16。它改写 T09 卡里「不写死后缀清单」那一句，T09 其余不变。

范围：

- 要改：`Plugins/Search/Common/FileQuery.swift` 的 `FileType`；清单放新文件 `Plugins/Search/Common/FileType+Known.swift`；测试 `SearchCommonTests`、`SearchIndexTests`、`SearchFilesTests`。
- 不许碰：`Files/`、`Index/` 的产品源码（T10 正在改）、查询语法、面板、`Core/Contracts`。

要点：

- 次序：先照现在的办法问系统；系统**归不进任何一类**时才查清单，不论这个后缀有没有登记（`.asf`、`.ipa` 登记了但不属于哪一类）。系统归好的不被清单改掉，`.ts` 现有的判断不变。
- 清单一个后缀只属于一类，全小写，按类写，看得出漏了什么。收常见的：
  - 代码：`go rs kt kts scala groovy gradle dart lua jl ex erl hs ml mli clj cljs vue svelte astro cs fsx vb jsx cjs pyi fish ps1 bat cmd graphql gql thrift tf hcl nix cmake zig nim sol asm wgsl scss sass less styl jsonc json5 conf cnf env properties editorconfig ipynb coffee`
  - 影片：`mkv vob asf`；音频：`ape alac dsf dff mka`；图片：`sketch fig xcf`（`.eps` 系统归文稿，照系统的）
  - 压缩包：`rar zst lz4 lzma br arj lzh apk ipa deb rpm`
  - 文稿：`rst tex adoc org mobi azw3 djvu wps et dps caj`
- 不收一看就有歧义的：`v d r m el lock mts exs`。拿不准的不收，写进报告。
- 只按后缀认。`Dockerfile`、`.gitignore`、`.env` 这类没有后缀的不管，与 T09 一致。文件夹与链接照旧不属于任何一类。
- **系统搜索一路靠 `identifiers`**：系统索引给没登记的后缀也记一个固定的类型编号（`dyn.…`），`mdimport -t` 看过，就是 `UTType(filenameExtension:)` 给的那个。把清单里每个后缀在这台电脑上的编号加进 `identifiers`，条件就能取回来；登记过的给登记的编号。取回来多了没关系，`FileMatcher` 会去掉。编号每次运行时现取，不写死；算一次存着。
- 索引一路用 `FileType.of`，不必改 SQL。

完成标准：

- [ ] `pkgtest.sh <目录> --filter '^(SearchCommonTests|SearchIndexTests|SearchFilesTests)\.'` 通过
- [ ] 清单里每个后缀都归到所列的那一类，或系统已归到别的类（测试不能因为装了某个应用而失败）；清单内没有重复、没有大写、没有点
- [ ] 系统认得的不受影响：`jpg svg docx html ts pdf zip` 与改前相同
- [ ] `identifiers` 盖得住：清单里每个后缀经 `UTType` 得到的类型，都在它那一类的编号或其下级里
- [ ] 索引与系统搜索替身各一例：`种类:代码` 找得到 `main.go`，`种类:影片` 找得到 `.mkv`，`种类:压缩包` 找得到 `.rar`；同名但别的后缀不混进来
