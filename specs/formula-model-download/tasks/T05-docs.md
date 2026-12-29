# T05 改旧条款与说明

指派：sonnet　　依赖：T03

背景：规格第 8 节。旧条款写着不下载模型、不联网，不改会互相矛盾。

范围：

- 规格第 8 节的表逐行改：`specs/ocr-formula/spec.md`、`specs/native-toolkit/spec.md`、`README.md`、`docs/status/device-tests.md`。
- `specs/ocr-formula/spec.md` 的「模型」一节同时改：文件现在放哪、重做后放到哪、要用新标签。
- `docs/README.md` 的索引去掉「实现中」。
- 只写事实，不重复本规格的内容，用链接。
- 不许碰：代码、脚本。

完成标准：

- [ ] `git grep -nE '不下载模型|模型随应用附带'` 只剩本规格引用旧说法的地方
- [ ] 改到的文档里相对链接都能打开
