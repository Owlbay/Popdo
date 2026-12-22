# Rectangle 与 macOS 窗口管理

[返回总览](../README.md) · [需求原稿第 7 节](../specs/native-toolkit/spec.md)

**举例**　正在用 Rectangle 的人可以先只开启 MacToolkit 的窗口菜单，用命令搜索「右半屏」调整当前编辑器。确认顺手后，再选择一组没有冲突的快捷键。拖动吸附可以继续由 Rectangle 负责。

## 本机与官方资料分开看

本机已有 Rectangle 2.0.6（构建 113），检查时进程正在运行。只读核对了应用包版本、相关快捷键与吸附偏好，未修改配置、未切换授权、未操控工作窗口。键值以本机 SDK 的按键码与修饰键定义解读。保存的配置不能证明当前全局注册一定成功。

| 动作 | 本机偏好中明确保存的组合 | MacToolkit 建议 |
|---|---|---|
| 左上、右上、左下、右下 | ⌃⌥1、⌃⌥2、⌃⌥3、⌃⌥4 | 同序可选，先检查占用 |
| 最大化 | ⌘回车 | 首选 ⌃⌥回车，避免覆盖部分应用的发送操作；如偏好旧键，可单独改绑 |
| 其他半屏、跨屏等 | 未从上述配置逐项确认所有有效键位 | 不推断现有快捷键。提供预设预览、逐项启用和还原 |

[Rectangle 官网](https://rectangleapp.com/)说明了快捷键、连续按键及拖到边角吸附的交互。以下按 [v2.0.6 首次设置](https://github.com/rxhanson/Rectangle/blob/v2.0.6/Rectangle/WelcomeWindow/WelcomeView.swift#L111-L114)、[按键映射](https://github.com/rxhanson/Rectangle/blob/v2.0.6/Rectangle/WindowAction/WindowAction.swift#L707-L735)、[跨屏](https://github.com/rxhanson/Rectangle/blob/v2.0.6/Rectangle/WindowCalculation/LeftRightHalfCalculation.swift#L74-L108)与[比例循环](https://github.com/rxhanson/Rectangle/blob/v2.0.6/Rectangle/WindowCalculation/CycleSize.swift#L20-L48)整理。预设和本机个性化配置可能不同。

| 参考方案 | 半屏操作 | 重复触发 |
|---|---|---|
| Rectangle 推荐预设 | ⌃⌥ 加方向键 | 左右半屏可向相邻显示器移动 |
| Spectacle 预设 | ⌘⌥ 加方向键 | 同侧比例按 1/2、2/3、1/3 循环 |
| MacToolkit 草案 | 允许单独选择键位，首选候选为 ⌃⌥ 加方向键 | 默认保持当前布局；可开启比例循环。跨屏使用单独命令，减少误移 |

[Rectangle 吸附热区](https://github.com/rxhanson/Rectangle/blob/v2.0.6/Rectangle/Snapping/SnapAreaModel.swift#L10-L30)会按屏幕方向改变。横屏侧边中段吸附左右半屏，靠近上下端还可触发上下半屏，底边分为三段；竖屏侧边提供三行布局，底边提供左右半屏。MacToolkit 草案优先提供可预期的四角、侧边、顶边及底边布局，竖屏三等分按高度计算，各热区可以单独关闭。

## 原生行为和验证重点

- [macOS 窗口平铺](https://support.apple.com/zh-cn/guide/mac-help/mchl118087b0/mac)有自己的边缘拖移和菜单栏填充选项。插件不能替用户关闭系统功能或退出 Rectangle。若出现两套预览，先关闭本插件的拖动吸附，保留菜单和无冲突快捷键。
- 使用[辅助功能接口](https://developer.apple.com/documentation/applicationservices/1460434-axuielementsetattributevalue)时目标应用可能拒绝设置位置或尺寸。应复核结果，不能用反复调整强行盖过应用限制。
- 以[显示器可用区域](https://developer.apple.com/documentation/appkit/nsscreen/visibleframe)计算布局，区分窗口最大化与系统全屏。例子：可用宽度 1440 点、左右外边距各 8 点、中间隙 8 点，左右各为 708 点。第二屏缩放不同时重新计算。
- 测试用两扇可调整窗口、一扇受最小尺寸限制的窗口和一个模态对话框。覆盖拖至角落、移出取消、跨屏接缝、权限撤销、应用排除、录制期间抑制吸附，以及停用后释放快捷键和监听。上述是验收方案，未执行真实排窗。
