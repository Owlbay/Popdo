# T05 小牛翻译

指派：opus　　依赖：T01

背景：国内能直接连、不用绑卡、免费量够日常用的一家。

范围：

- 要改：新建 `Plugins/Translate/Niu/`（`NiuVendor`、`NiuLanguages`、`NiuSign`）与 `Tests/TranslateNiuTests/`。
- 不许碰：其余全部。
- 可参照：`Plugins/Translate/Youdao/`：同样是应用 ID 加密钥、表单末尾追加时间与签名、多行用换行连。

要点：

- **先对一遍官方文档**：规格里小牛的请求、签名、错误码、上限只有一个人查过。有出入的写进报告，照官方文档改规格要先问主会话。
- 接口用 `POST /v2/text/translate`，不用旧版 `NiuTransServer`（密钥放在参数里，也可能停用）。
- `timestamp` 是毫秒，有道的是秒。
- 签名：密钥（参数名 `apikey`）与全部非空参数按参数名升序拼成 `k=v&k=v` 取 MD5，`authStr` 自己不参加。官方文档给没给可对照的样例要先查；没有就在报告里写明「签名只按文字说明实现，等真账号验证」，不要自己造一个「官方样例」。
- 长度按 UTF-16 算，与它的文档一致。
- 换行保不保留文档没写：行数对不上就整块给，`segments` 为空，不猜。
- 13001 既可能是额度不足，也可能是没开通，文字照规格，不说死。

资料：<https://niutrans.com/documents/contents/transapi_text_v2>、<https://niutrans.com/documents/contents/question/9>

完成标准：

- [ ] `pkgtest.sh <目录> --filter '^ContractsTests\.'` 通过（用词、颜色、按钮名称）
- [ ] `pkgtest.sh <目录> --filter '^TranslateNiuTests\.'` 通过，含规格验收里对它的各条
