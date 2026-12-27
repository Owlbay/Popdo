# T35 安装包降到 35 MiB 以内

指派：opus　　依赖：无。先于 T32

背景：T29 量出 Release 产物 36.94 MiB，超过规格上限 35 MiB（`specs/native-toolkit/spec.md`、`specs/multilingual/spec.md` 的验收标准）。打开英文只占 2,837 字节，超标早就有了。主因是 Release 的可执行文件没有去掉符号：对一份拷贝去掉后，可执行文件从 35.8 MB 降到 15.4 MB。没有试过去掉以后能不能正常运行。

范围：

- 要改：`Config/Base.xcconfig` 或 `Config/App.xcconfig`（只对 Release），说明体积或构建方法的文档里不符的地方。
- 不许碰：产品源码、`DEVELOPMENT_LANGUAGE`、签名与加固的设置、上限数字。Debug 不变，测试不受影响。

要点：

- 用构建设置去符号，不加构建脚本。去掉以后还要能签名（ad hoc、加固运行时照旧）、dSYM 照样生成并与可执行文件的 UUID 对得上，崩溃日志才看得懂。
- 说清去的是哪一类符号、为什么这一类。留意反射、按名字找类（`NSClassFromString`、服务菜单与 AppleScript 的入口、SwiftUI 预览以外的运行时查找）、`stagecheck` 用到的链接映射还能不能用。
- 除了符号，再看一眼产物里有没有不该带的（测试资源、重复的图、源文件），有就列出来，不顺手删。

完成标准：

- [ ] `stagecheck build` 的体积不超过 35 MiB，前后两个数写进报告
- [ ] `codesign --verify --strict` 通过，加固运行时与权利和以前一样；dSYM 的 UUID 对得上，用一个地址验证能还原出函数名
- [ ] 去符号的产物真的能启动：不碰用户的 `/Applications` 与偏好，不上屏、不抢焦点；做不到就写「没有验证」，由主会话在用户离开时做
- [ ] Debug 与应用测试照常
