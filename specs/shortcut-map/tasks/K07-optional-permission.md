# K07 可选权限

指派：opus　　依赖：无

背景：清单里现在只有必需权限：缺了它动作不执行，问过没给时功能页出警告条、侧栏画三角。新面板的「辅助功能」不是这样，没有它只是少一组内容（规格第 8 节）。这张卡加「可选权限」（F7）：照已有的三态列出来，让用户知道有这回事，但哪一态都不算「需要处理」。

范围：

- 要改
  - `Packages/Toolkit/Sources/Core/Contracts/Manifest.swift`：`ComponentManifest` 新增 `optionalPermissions`（权限 → 用途说明），构造参数放在最后并带默认值。只增不改。
  - `App/PluginCenter/PluginCenterModel.swift`、`App/Settings/Features/FeaturePage.swift`、`App/Settings/PermissionsData/PermissionsDataModel.swift`。
  - 新建 `AppTests/OptionalPermissionTests.swift`，套件名「可选权限」，**不带** `.ownsScreen`，只测模型。
- 不许碰：必需权限的现有行为、`StatusMenu.swift`、`SidebarEntry.swift` 的字段。
- 可参照：同几个文件里必需权限是怎么列、怎么算「缺」的；界面规格 7.2、7.4 的三态表。
- 照画板：KeysSettings 里「权限」那一组。

要点：

- 三态与必需权限用同一套判断（`isGranted`、`wasAsked`），不另造两态：

  | 状态 | 条件 | 显示 |
  |---|---|---|
  | 已允许 | 已授予 | 「已允许」 |
  | 去允许 | 问过，仍没给 | 按钮「去允许」，点了打开系统设置。不调用 `request` |
  | 用到时询问 | 没问过 | 只有文字「用到时询问」，没有按钮 |

  没问过时不给按钮：从没请求过的权限，系统设置的列表里通常还没有本应用，用户过去找不到开关。第一次请求由用到它的功能自己发起（新面板里的「去允许」）。
- 功能页：声明了可选权限的功能，多一组「权限」，每个权限一行：名称、用途、右边照上表。没声明的功能没有这一组。
- 「权限与数据」页：那一种权限的行里，把可选权限的用途也列进去。一种权限只被当作可选权限用到时，这一行哪一态都不算需要处理。
- 缺可选权限**不算**需要处理，问过没给也不算：功能页不出警告条，侧栏不画三角，筛选「需要处理」不包含它，菜单栏图标不变。
- 同一个权限在一个组件里既是必需又是可选时，按必需算。
- 设置页任何地方都不因为可选权限调用 `request`。
- 现有组件都没有声明可选权限，它们的页面一个像素都不该变。

完成标准（「通过」的定义见 [README](README.md)）：

- [ ] `swift test --package-path Packages/Toolkit --filter ContractsTests` 通过
- [ ] `xcodebuild -scheme MacToolkit -destination 'platform=macOS,arch=arm64' build-for-testing` 成功
- [ ] 统一跑（主会话，用户离开时）：`xcodebuild -scheme MacToolkit -destination 'platform=macOS,arch=arm64' test -only-testing:AppTests/可选权限 -only-testing:AppTests/功能页 -only-testing:AppTests/权限与数据 -only-testing:AppTests/功能管理` 通过。套件「可选权限」里新增：三态各一例（没问过是「用到时询问」且没有按钮；问过没给是「去允许」；已允许是「已允许」）；三态下 `needsAttention` 都为假、都没有警告条；「去允许」打开系统设置、没有调用 `request`；没声明可选权限的功能没有「权限」一组；既必需又可选的按必需算
