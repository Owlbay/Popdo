# Popdo 开发约定

只待在菜单栏的原生 macOS 工具，功能都是可单独开关的插件。仓库是公开的：不写密码、密钥、本机的应用清单、文件名和窗口标题。

## 结构

| 目录 | 内容 |
|---|---|
| `App/` | 外壳与装配；`App/Composition/Plugins.swift` 登记全部插件 |
| `Packages/Toolkit/Sources/` | `Core` 契约与运行时、`Services` 系统能力、`Shared` 外观与文字、`Plugins` 各功能 |
| `Packages/Toolkit/Tests/`、`AppTests/` | 包测试、装配后的应用测试 |
| `specs/<功能>/spec.md` | 那个功能的唯一依据；做完后只留它 |
| `docs/` | 其余文档，索引在 [docs/README.md](docs/README.md) |

## 命令

| 命令 | 做什么 |
|---|---|
| `make check` | 依赖方向、用词、多语言、组件清单；提交前必跑 |
| `make test T=<测试目标>` | 跑一个包测试目标 |
| `make app-test S=<套件类型名>` | 跑一个应用测试套件，名称是中文类型名 |
| `make build` | Release 构建，产物在 `build/release/Build/Products/Release/` |

- 只跑改到的功能，不每次跑全部。
- 输出里有 `Test run with N tests … passed` 且 N 不为 0 才算通过；名称没匹配上时命令也会成功。
- **会弹窗、抢键盘的只在没人用电脑时跑**：带 `.ownsScreen` 的应用套件，以及会建窗口、发按键的包测试目标（如 `HotkeysTests`）。

## 规则

- 组件只依赖契约、所需服务、共享外观和本插件的公共部分，不导入别的组件。
- 界面文字用 `tr(…)` 取，不写死；加了新字后编译，跑 `scripts/languages/sync.sh <模块>`，再补英文。译名照 [用词表](specs/multilingual/glossary.md)，做法见 [scripts/languages](scripts/languages/README.md)。
- 增减组件时同步改 `scripts/stage-reports/combos.json` 和 `AppTests/DeliveryTests.swift`。
- 只能在真机上确认的，加进[能力测试清单](docs/status/device-tests.md)，不当作已测。
- 发版照 [scripts/release](scripts/release/README.md)，由用户批准后才公开。
