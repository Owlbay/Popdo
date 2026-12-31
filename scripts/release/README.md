# 发一版

给发布的人用。应用在 GitHub 上构建，在本机签名：更新签名的私钥只在你的钥匙串里，不放上 GitHub。脚本只打包、签名、核对，不推送、不发布。

| 脚本 | 做什么 |
|---|---|
| `make-key` | 建更新签名的钥匙，整个项目只运行一次 |
| `build.sh <目录>` | 从零构建应用，不签名。GitHub 上的「打包」和 `pack.sh` 都用它 |
| `pack.sh --run <编号>` | 取 GitHub 上那次构建的应用，签名，做出三个附件 |
| `pack.sh` | GitHub 用不了时：在本机从零构建，再签名，做出三个附件 |
| `check.sh <目录>` | 用应用包里的公钥核对三个附件，再看应用包的标识、版本、签名与架构，以及应用内的文件合计不超过 35 MiB |
| `check-model.sh` | 从网上下载公式模型的两个权重，与仓库里的逐字节比对 |

## 第一次：建钥匙

已装的 Popdo 只认这把钥匙签过的更新。

1. 运行 `scripts/release/make-key`。私钥存进登录钥匙串，屏幕上只出现公钥。
2. 把公钥填到 `Config/App.xcconfig` 的 `UPDATE_PUBLIC_KEY`，提交。
3. 马上备份私钥：打开「钥匙串访问」，在「登录」里找到 `Popdo update signing key`，双击，勾「显示密码」，把那一串存进密码管理器。不要存成文件，不要发给别人。

**换了电脑**：在「钥匙串访问」里新建密码项，名称填 `Popdo update signing key`，账户填 `Popdo`，密码填备份的那一串。再运行 `make-key`，打印的公钥应当与 `Config/App.xcconfig` 里的一样。

**私钥丢了**：已装的版本再也收不到更新，只能请每个人手动装一次。这时先清空 `UPDATE_PUBLIC_KEY`，再从第 1 步重来。

**私钥泄露了**：别人能签出 Popdo 会接受的更新。同样要换一把，并请每个人手动装一次。

## 发布模型

公式模型的两个权重不随应用附带，应用从 `model-formula-1` 这个发布里下载。地址、大小、SHA-256 写死在应用里，**附件不在或对不上，用户的公式就用不了**。只在第一次和换模型时做，且要在发应用之前。

- 附件发布后不改、不删，发布也不删：已装的版本一直认这几个地址。换模型用新标签 `model-formula-2`，应用随新版本改认它。
- 把标题、说明和附件给用户看，**用户批准后才能上传**。
- 标签不是版本号，检查更新会跳过它。

1. 上传时改名。`gh` 按文件名当附件名，所以先复制到一个空目录，命令在仓库根目录运行：

   ```bash
   dir=$(mktemp -d)
   cp Packages/Toolkit/Tests/OCRFormulaTests/Weights/encoder.bin $dir/formula-encoder.bin
   cp Packages/Toolkit/Tests/OCRFormulaTests/Weights/decoder.bin $dir/formula-decoder.bin
   cp Packages/Toolkit/Sources/Plugins/OCR/Formula/Model/LICENSE $dir/LICENSE
   gh release create model-formula-1 --draft --prerelease --target <已推送的提交> --title "公式模型 1" --notes-file <说明> \
     $dir/formula-encoder.bin $dir/formula-decoder.bin $dir/LICENSE
   ```

2. 公开：`gh release edit model-formula-1 --draft=false`。草稿的附件不登录下载不到，要公开后才能核对。
3. 运行 `scripts/release/check-model.sh`。通过之前不发应用。

## 每一版

发应用前先运行 `scripts/release/check-model.sh`，确认模型附件还在、内容对得上。

1. 改 `Config/Base.xcconfig`：`MARKETING_VERSION` 和 `CURRENT_PROJECT_VERSION` 都要变大。提交并推送。
2. 在 GitHub 上构建，记下打印的编号，等它通过：

   ```bash
   gh workflow run package.yml --ref main
   gh run list --workflow package.yml --event workflow_dispatch --limit 1
   gh run watch <编号> --exit-status
   ```

3. 本机停在构建的那个提交上，运行 `scripts/release/pack.sh --run <编号>`。不是从 `main` 手动运行的、没通过的、提交对不上的，它都不收。系统问能不能读钥匙串时，输入登录密码，点「始终允许」。工具重新编译过就会再问。
4. 写发布说明，附上 `pack.sh` 打印的 SHA-256。把标题、说明、附件和提交给用户看，**用户批准后才能往下做**。
5. 建草稿 Release，三个附件一起传：

   ```bash
   cd build/release-0.3.0
   gh release create v0.3.0 --draft --target "$(cat commit.txt)" --title "Popdo 0.3.0" --notes-file notes.md \
     Popdo-0.3.0-arm64.zip update.json update.json.sig
   ```

6. 把传上去的下载到一个空目录，再核对一遍：

   ```bash
   gh release download v0.3.0 --dir <空目录>
   scripts/release/check.sh <空目录>
   ```

7. 通过后公开：`gh release edit v0.3.0 --draft=false`。没齐就公开，正好在查的人会读到半个版本。

`build/release-<版本>` 里的 `Popdo.app.dSYM` 和 `commit.txt` 一直留着，崩溃记录靠它们还原。

## 试这套脚本

不要用正式的钥匙。把 `POPDO_RELEASE_KEYCHAIN` 设成一个临时钥匙串文件的路径，公钥用参数传：`pack.sh UPDATE_PUBLIC_KEY=<临时公钥>`。这样打出的包不能发布。
