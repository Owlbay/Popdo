# 发一版

给发布的人用。脚本只打包、签名、核对，不推送、不发布。

| 脚本 | 做什么 |
|---|---|
| `make-key` | 建更新签名的钥匙，整个项目只运行一次 |
| `pack.sh` | 从零构建，做出三个附件 |
| `check.sh <目录>` | 用应用包里的公钥核对三个附件，再看应用包的标识、版本、签名与架构 |

## 第一次：建钥匙

已装的 Popdo 只认这把钥匙签过的更新。

1. 运行 `scripts/release/make-key`。私钥存进登录钥匙串，屏幕上只出现公钥。
2. 把公钥填到 `Config/App.xcconfig` 的 `UPDATE_PUBLIC_KEY`，提交。
3. 马上备份私钥：打开「钥匙串访问」，在「登录」里找到 `Popdo update signing key`，双击，勾「显示密码」，把那一串存进密码管理器。不要存成文件，不要发给别人。

**换了电脑**：在「钥匙串访问」里新建密码项，名称填 `Popdo update signing key`，账户填 `Popdo`，密码填备份的那一串。再运行 `make-key`，打印的公钥应当与 `Config/App.xcconfig` 里的一样。

**私钥丢了**：已装的版本再也收不到更新，只能请每个人手动装一次。这时先清空 `UPDATE_PUBLIC_KEY`，再从第 1 步重来。

**私钥泄露了**：别人能签出 Popdo 会接受的更新。同样要换一把，并请每个人手动装一次。

## 每一版

1. 改 `Config/Base.xcconfig`：`MARKETING_VERSION` 和 `CURRENT_PROJECT_VERSION` 都要变大。提交并推送。
2. 运行 `scripts/release/pack.sh`。系统问能不能读钥匙串时，输入登录密码，点「始终允许」。工具重新编译过就会再问。
3. 写发布说明，附上 `pack.sh` 打印的 SHA-256。把标题、说明、附件和提交给用户看，**用户批准后才能往下做**。
4. 建草稿 Release，三个附件一起传：

   ```bash
   cd build/release-0.3.0
   gh release create v0.3.0 --draft --prerelease --target "$(cat commit.txt)" --title "Popdo 0.3.0" --notes-file notes.md \
     Popdo-0.3.0-arm64.zip update.json update.json.sig
   ```

5. 把传上去的下载到一个空目录，再核对一遍：

   ```bash
   gh release download v0.3.0 --dir <空目录>
   scripts/release/check.sh <空目录>
   ```

6. 通过后公开：`gh release edit v0.3.0 --draft=false`。没齐就公开，正好在查的人会读到半个版本。

`build/release-<版本>` 里的 `Popdo.app.dSYM` 和 `commit.txt` 一直留着，崩溃记录靠它们还原。

## 试这套脚本

不要用正式的钥匙。把 `POPDO_RELEASE_KEYCHAIN` 设成一个临时钥匙串文件的路径，公钥用参数传：`pack.sh UPDATE_PUBLIC_KEY=<临时公钥>`。这样打出的包不能发布。
