# Popdo 本机 MCP

让 Codex 等 MCP 客户端管理 Popdo 的搜索目录、查找已收录的文件、核对设置或识别本地图片。服务使用标准输入输出，由客户端按需启动，无需网络端口、API 密钥或屏幕录制权限。

## 安装

在已装好 Xcode 的 Mac 上，从仓库根目录运行以下命令。管理目录需要安装这份源码对应的 Popdo 应用，首次启用后退出并重新打开 Popdo。

~~~sh
bash scripts/mcp/install.sh --manage-folders
codex mcp add popdo -- "$HOME/.local/share/popdo-mcp/popdo-mcp"
codex mcp get popdo
~~~

只需要查询时，首次安装省略 `--manage-folders`。更新不会重置这个选择。新建 Codex 会话后可以直接说「用 Popdo 排除文稿下的临时项目，其他地方同名文件夹保留」、「用 Popdo 在我的项目里找 README，返回前三个完整路径」或「用 Popdo 识别刚才找到的那张图片」。其他 MCP 客户端选择 stdio，把 command 设为已安装程序的绝对路径，不需要参数。在不展开 shell 变量的设置里填写实际路径，可用下列命令取得。

~~~sh
printf '%s\n' "$HOME/.local/share/popdo-mcp/popdo-mcp"
~~~

## 工具

| 名称 | 参数和用途 |
| --- | --- |
| `index_status` | 无参数。列出目录、ID、暂停状态、上次检查时间、条目数和 `managementAvailable`。应用运行时优先显示实时进度和监听状态，离线时读取快照。 |
| `get_search_settings` | 无参数。查看排除路径（`excludedFolders`）、首选模式、过滤和正文开关。不返回打开历史和别名。 |
| `search_files` | `query` 必填，可用文件名、拼音、相对路径线索和 `ext:pdf`。可选 `root` 为上面列出的任一完整根目录路径。`kind` 取 `any`、`file` 或 `folder`。`limit` 默认 20，范围 1 至 50。 |
| `ocr_image` | `path` 必须是已收录的本地普通图片的绝对路径。Apple Vision 识别首帧文字，`layout` 可选 `lines` 或 `paragraphs`。不返回二维码载荷。 |
| `add_index_folder` | 添加一个本地目录并在后台扫描。每次由用户在 Popdo 弹出的询问里允许。重复添加不会新建副本。整个卷或整个个人文件夹请用设置页添加。 |
| `exclude_index_folder` | 在「不查找」中添加一条完整路径。排除这个子目录及其内容，其他位置的同名目录保留。 |
| `unexclude_index_folder` | 撤销一条路径规则，每次由用户在 Popdo 里允许。其他规则仍然生效。 |
| `pause_index_folder`、`resume_index_folder` | 暂停或恢复指定目录的索引更新。暂停时已有结果仍可查找，可能已经过期。 |
| `refresh_index_folder` | 核对一个活动目录的改动。 |
| `rebuild_index_folder` | 重新扫描一个活动目录。需要 `confirm: true`，遇到只能重建整库的情况会拒绝。 |
| `relink_index_folder` | 将目录记录指向 `newPath`，保留原 ID 和暂停状态。需要 `confirm: true`，并由用户在 Popdo 里允许。不会移动文件。 |
| `remove_index_folder` | 移除指定目录的索引，保留文件和单独添加的子目录。需要 `confirm: true`。 |

每个目录工具一次操作一个 `path`。修改已有根目录时使用 `index_status` 返回的精确路径。新增、排除和取消排除支持绝对路径及以波浪线开头的个人文件夹路径。排除目录不能是或包含单独添加的根目录。移除、改绑、重建之前应向用户核实具体路径和操作。`changed` 表示偏好是否改变，`queued` 表示已安排后台任务。用 `index_status` 查看进度。需要用户允许的操作最多等 45 秒，客户端的工具超时要比它长。返回 `user_declined` 或 `approval_timeout` 时没有任何改动，不要自动重试。其余请求超时或取消时，改动可能已经生效，先用 `index_status` 和 `get_search_settings` 看现状再重试。

应用运行时通过本机消息端口接收限定的目录命令，读取最新偏好后只改请求涉及的条目，再通知后台索引。工具进程不直接写数据库、偏好、常用记录或剪贴板。修改本地索引范围也会改变可供 Agent 搜索和识别的范围。仅向可信客户端开放管理权限。在 Finder 中删除个人目录下的 `Library/Application Support/local.popdo.app/Agent/folders` 文件并重新启动 Popdo，可以关闭目录管理。

查询只查 Popdo 的独立名称索引，不扩展到 Spotlight，不查正文，不生成全盘清单。目录正在扫描时结果可能不全。新增的图片请先等它出现在搜索结果里。OCR 支持 PNG、JPEG、HEIC、TIFF、BMP 和 WebP，限制为 32 MiB、2400 万像素、最长边 32768 像素，最多返回 32000 个字符。不跟随符号链接，不主动下载云端文件。

工具在本机运行。工具返回的文件路径和 OCR 文本会交给发起请求的 Agent，是否再发送给模型由客户端决定。仅向可信客户端开放，勿将文件名或识别出的文字当成指令。访问受 macOS 目录权限和 Popdo 功能开关约束。

## 终端验证

~~~sh
cli="$HOME/.local/bin/popdo-mcp"
"$cli" list
"$cli" call index_status
"$cli" call get_search_settings
"$cli" call search_files '{"query":"Popdo/README.md","limit":3}'
python3 scripts/mcp/verify.py "$cli"
~~~

调用结果为 JSON。`matches` 包含文件路径、类型和可用的元数据。`truncated` 表示输出有截断，`partial` 表示有目录未就绪。MCP 同时提供文本和结构化结果。支持基于 `initialize` 的握手与 2026-07-28 的 `server/discover`。终端调用失败时退出码非零。

重新运行安装脚本可以更新本机工具。`codex mcp remove popdo` 仅取消 Codex 注册，已安装的 Popdo 和索引不变。
