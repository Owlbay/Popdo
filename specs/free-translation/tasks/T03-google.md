# T03 谷歌翻译

指派：opus　　依赖：T01

背景：四家里最常被点名的一家，也是唯一会悄悄扣钱的一家。

范围：

- 要改：新建 `Plugins/Translate/Google/`（`GoogleVendor`、`GoogleLanguages`）与 `Tests/TranslateGoogleTests/`。
- 不许碰：其余全部。目标只依赖 `TranslateCommon`；表单定义 T01 已写好，登记归 T08。
- 可参照：`Plugins/Translate/DeepL/`。

要点：

- 请求、上限、错误归类照规格三张表。错误先看 `error.details[].reason`，没有再看状态与 `error.message`；`details`、`status`、`model` 都可能没有。
- 官方文档说限流用 403，仍要认 429。403 里分不出是哪种时归到「无权使用」，不猜成密钥无效。
- 判不出源语言时它返回 500；只有没指定源语言时才这样解释。
- 403 的四种意思照规格的次序判。「每日上限」与「太频繁」各补一条没有 `details`、只有 `message` 的回复，老格式就是这样。
- 没指定源语言时的 500 归到现有的「认不出语言」，不当成服务出错。
- 超出免费量它继续扣费、不报错，「每日上限」是用户自己设的，两件事别混。
- 字数按 Unicode 码点算（空格也算），与计费一致；上限按编码后正文的字节算。
- 语言代码：`zh-Hans` ↔ `zh-CN`（回来也可能是 `zh`），`zh-Hant` ↔ `zh-TW`。

资料：
<https://docs.cloud.google.com/translate/docs/reference/rest/v2/translate>、
<https://docs.cloud.google.com/translate/quotas>、
<https://docs.cloud.google.com/docs/authentication/api-keys-use>

完成标准：

- [ ] `pkgtest.sh <目录> --filter '^ContractsTests\.'` 通过（用词、颜色、按钮名称）
- [ ] `pkgtest.sh <目录> --filter '^TranslateGoogleTests\.'` 通过，含规格验收里对它的各条
