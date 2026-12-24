# K07 可选权限

由 [F01](../../native-toolkit/tasks/F01-contracts.md)（清单字段）、[F06](../../native-toolkit/tasks/F06-settings.md)（不算「需要处理」）、[F08](../../native-toolkit/tasks/F08-permissions.md)（按组件请求）完成；功能页上那一行归 [K09](K09-shortcuts-map.md) 与 [K10](K10-registration.md)。本卡不单独派。

对照：

| 原来要求 | 归谁 | 说明 |
|---|---|---|
| 清单新增 `optionalPermissions`，带默认值 | F01 | 形状不同：它是 `Set<Permission>`，用途照旧写在 `permissions` 里 |
| 功能页不出警告条、侧栏不画三角、筛选「需要处理」不含它 | F06 | 算法是「问过仍没给的：动作权限 ∪（清单权限 − 可选权限）」 |
| 菜单栏图标不变 | 不用做 | 图标本来就不看权限 |
| 功能页的「权限」一组：每个权限一行，三态 | K09 画，K10 登记 | F06 的完成标准里没有这一行。用框架的设置区（`SettingsContext`、`SettingsSection` 的 `.page` 位置）放进去，不改功能页 |
| 问过没给时按「去允许」打开系统设置，不发起请求；没问过时没有按钮 | K09 | 用 `context.permissions` 判断，按钮走 `context.reveal` 的 `.permission` |
| 「权限与数据」页把可选权限的用途也列进去 | 现状已满足 | 它读的就是 `permissions` 里的用途 |
| 「权限与数据」页：一种权限只被当作可选用到时，哪一态都不算需要处理 | F06（已写进它的完成标准） | `PermissionsDataModel.needsAttention` 现在只看「问过没给」，要扣掉只被当作可选用到的。K10 有一条用例守着 |
| 同一个权限既必需又可选时按必需算 | F06（已写进它的完成标准） | 算法是「动作权限 ∪（清单权限 − 可选权限）」。现在没有组件这样写 |
| 没有声明可选权限的组件，页面不变 | F06 | |
