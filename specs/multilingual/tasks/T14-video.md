# T14 录屏

指派：sonnet　　依赖：T02、T03、T05、T06、T07、T08

范围：`Plugins/Record/Common`、`Plugins/Record/Video`，150 处。

照[搬一块文字怎么做](README.md#搬一块文字怎么做)，另外：

- 结果窗（`ResultWindow.swift:88-100`）最小宽 640，标题和按钮不收缩，明细会被压没。英文按钮合计由 84 变 128：明细可以截断但要留得住尺寸和大小。
- 恢复、放弃的询问是整段说明，改写成短句，不逐字译。
- 「没有录到画面」的原因由 T05 改成按种类判断，这里只取字，不要再拿文字比。
- 文件名同 T11。

完成标准（另加总览里那五条）：

- [ ] `pkgtest.sh <目录> --filter '^(RecordCommonTests|RecordVideoTests)\.'` 通过或记待补
