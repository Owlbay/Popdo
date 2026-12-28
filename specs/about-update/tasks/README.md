# 关于页与升级：任务卡

规格见 [../spec.md](../spec.md)。测试怎么跑、什么算通过，照 [shortcut-map 的约定](../../shortcut-map/tasks/README.md)：脚本由主会话给，不联网，不碰真的 `/Applications`。

| 卡 | 内容 | 指派 | 依赖 |
|---|---|---|---|
| [T01](T01-trial.md) | 真机试验：替换、隔离标记、权限 | opus | 无 |
| [T02](T02-boards.md) | 画板 | sonnet | 无 |
| [T03](T03-manifest.md) | 版本、清单、验签、挑选 | opus | 无 |
| [T04](T04-download.md) | 下载、核对、状态机 | opus | T03 |
| [T05](T05-replace.md) | 替换、报到、退回 | opus | T01、T04 |
| [T06](T06-about-page.md) | 关于页 | sonnet | T02、T04 |
| [T07](T07-triggers.md) | 自动检查、首次窗口、菜单、搜索 | opus | T05、T06 |
| [T08](T08-release-scripts.md) | 发版脚本 | opus | T03 |
| [T09](T09-docs.md) | 文档与真机清单 | sonnet | T07、T08 |

「自动安装」（规格第 6 节）要等开放问题 1 选了固定签名、T01 证明权限能保留，再补一张卡。
