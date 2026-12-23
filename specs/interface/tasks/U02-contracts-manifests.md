# U02 契约新增与组件清单

指派：opus　　依赖：无

背景：后面的卡要用到几样契约里还没有的东西（组件图标、工具栏分组、固定键是否列出、是否问过权限、未保存项的缩略图、组件正在保持的状态）。集中在这一张卡加完，并把三个截图组件清单里的标题、图标、固定键一次改到位，后面的卡不再碰这些行。

## 范围

要改的文件：
- `Packages/Toolkit/Sources/Core/Contracts/Manifest.swift`、`Identifiers.swift`、`HostServices.swift`、`Component.swift`、`Hosting.swift`。
- `Packages/Toolkit/Sources/Core/CommandRouting/CommandRouter.swift`（汇总各组件正在保持的状态）。
- `Packages/Toolkit/Sources/Plugins/Capture/Shot/ShotComponent.swift`、`Editor/EditorComponent.swift`、`Editor/Document.swift`（只改 `Tool` 的标题）、`Pin/PinComponent.swift`（清单与 `holdings`）。
- `Packages/Toolkit/Sources/TestSupport/FakeHostServices.swift`；`FakeHostComponent.swift`（第 5 行的标题「MacToolkit」改「一下」，U18 的扫描会查到它）。
- `App/Shell/System/SystemPermissions.swift`：只加「是否问过」的实现（读第 41 行已有的 `host.askedPermission.<权限>` 键）。
- 受影响的测试（见下）。

不许碰：契约里已有的签名与已有参数的次序；`contractVersion`；`Package.swift`（归 U03）；`App/Shell/HostComponent.swift`（宿主动作的标题归 U04）；各组件清单以外的界面代码。

可参照：现有带默认值的写法 `Manifest.swift:121-139`（`ActionDescriptor.init`）、`Component.swift:15-28`（协议扩展里的默认实现）。

## 照哪些画板

无界面。清单里的标题与图标对照 BaseMenuAll、SettingsShot、LongPinMenu、BaseKeysFixed。

## 要点

- 新增项逐条见规格「15 契约新增」。全部只增不改、带默认值。
- 清单行要改成的样子：
  - 截图 `ShotComponent.swift:8-16`：五个动作标题不变；固定键标题改短（「复制」⏎、「取消」Esc）；补上已经实现的选区按键声明：空格「从中央开始」、Tab「换屏」、方向键「移动 1 像素」。声明的次序就是固定按键页上的次序，照规格第 8 节的表：复制、从中央开始、换屏、移动 1 像素、取消。⌘S 不在本卡（行为还没有，归 U14，它插在「复制」后面）。
  - 编辑 `EditorComponent.swift:7-26`：`Tool` 标题「实色遮挡」改「遮挡」（`Document.swift:98` 附近）；固定键标题「另存为 PNG」改「保存」、「复制并继续」改「复制」；只把撤销、重做、复制、保存标为列出，其余标为不列出。
  - 贴图 `PinComponent.swift:7-21`：组件标题「贴图」，简介照规格用词；「恢复全部贴图」改「显示隐藏的贴图」；动作别名里加上旧叫法「图钉」（「钉图」已经在，留着）；新增界面 `pin` 下的固定键「关闭 ⌘W」「复制 ⌘C」（这两个键现在就有效，见 `PinComponent.swift:222-267` 的菜单）。
  - 三个组件各给一个组件图标。
  - 截图工具栏里的标注动作（画笔、荧光笔、马赛克、遮挡，以及更多里的箭头、直线、矩形、椭圆、文字、编号、裁剪）在 `EditorComponent.swift:31-37` 生成时标上「标注」分组。
- `PinComponent` 实现 `holdings`：有隐藏的贴图时给一条「显示隐藏的贴图」，数量是隐藏张数，操作动作是现有的 `restoreAll`。穿透那一条归 U17。
- `UnsavedItem` 的「保存后的位置」做成在主线程上取值的闭包，默认返回空（原因见规格第 15 节）。本卡只加字段，不去填：`EditorComponent.swift:98-102`、`PinComponent.swift:315-323` 生成未保存项的代码不动，归 U16、U17。
- `PermissionAccess.request` 的注释不动：设置页不调用它。
- `CommandRouter` 汇总时只问已经活着的组件，不为此创建实例。
- 本卡不改任何界面的样子：工具栏、菜单暂时不读新字段。

## 要改的现有测试

- 包：`ContractsTests/ContractsTests.swift`、`ComponentTests.swift`（新增字段的默认值）；`CaptureEditorTests`、`CapturePinTests`、`CaptureShotTests`、`CaptureFlowTests` 里断言标题或固定键的地方。
- 应用：`AppTests/CaptureFlowTests.swift:175`、`AppTests/EditorTests.swift:78`（都断言「实色遮挡」）；`AppTests/PinTests.swift` 里断言「恢复全部贴图」或组件名的地方。`AppTests/ShortcutTests.swift:392`、`:402` 用的是测试自带的功能和宿主清单，不受本卡影响，不要动。
- 新增：默认值不变的断言；`holdings` 在隐藏 2 张时数量为 2、全部显示后为空；路由不为汇总创建实例。

## 完成标准

- [ ] `cd Packages/Toolkit && swift test` 全部通过。
- [ ] `xcodebuild -scheme MacToolkit -destination 'platform=macOS,arch=arm64' test` 全部通过。
- [ ] `git diff Packages/Toolkit/Sources/Core/Contracts` 里没有删除或改动已有的公开声明，只有新增。
- [ ] 报告里列出每个新增项的最终名字，供后面的卡引用。
