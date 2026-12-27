# T06 LibreTranslate

指派：opus　　依赖：T01

背景：文字只到用户自己的机器，没有额度。唯一一家地址由用户填、密钥可以没有的。

范围：

- 要改：新建 `Plugins/Translate/Libre/`（`LibreVendor`、`LibreLanguages`）与 `Tests/TranslateLibreTests/`。
- 不许碰：其余全部。不许导入或抄它的代码（AGPL），只照公开的接口说明写。
- 可参照：`ProviderKind.paddleOCR`（地址必填、密钥选填）；有道的表单写法。

要点：

- 表单里只放一个 `q`，各行用换行连；写几个它只认第一个。
- 中文发 `zh`、`zt`，新旧版本都收；回来的 `zh`、`zh-Hans`、`zt`、`zh-Hant` 都要认。
- 403 有三种意思，看正文区分；缺密钥它回的是 400。判据逐字照规格的错误表，每条一个样本。
- `needsSecret` 为假。没填密钥时请求里不出现 `api_key`。
- 它的错误只有一句英文 `error`，不照搬给用户；归不进表里的报状态码。
- 用户填的地址可能带路径（反向代理），照现有的地址规则接在后面，不要去掉。
- 界面与代码里可以写「LibreTranslate」指明兼容谁，不做成像是它出品的样子。

资料：<https://docs.libretranslate.com/api/operations/translate/>

完成标准：

- [ ] `pkgtest.sh <目录> --filter '^ContractsTests\.'` 通过（用词、颜色、按钮名称）
- [ ] `pkgtest.sh <目录> --filter '^TranslateLibreTests\.'` 通过，含规格验收里对它的各条
