# E15 命令也能分词找

指派：sonnet　　依赖：E01

背景：应用和文件都能用几个词一起找，命令拿整句去比，`截图 识字` 找不到「截图识字」。

范围：

- 要改：`Core/Contracts/CommandSearch.swift` 只改算法；`ContractsTests`。
- 不许碰：它的公开写法、`App`。

要点：

- 先照原样比整句；整句没命中才按空格分词，每个词都要命中，级别取最差的一个。
- 每个词可以命中名称、叫法或功能名里的任意一个。
- 结果的次序在原来能命中的输入上一条不变。
- 动作层的筛选用的是同一个函数，一起变好。

完成标准：

- [ ] `pkgtest.sh <目录> --filter '^ContractsTests\.'` 通过
- [ ] `apptest.sh <目录> -only-testing:AppTests/搜索规则 -only-testing:AppTests/搜索面板的动作` 通过
- [ ] `截图 识字`、`识字 截图` 都命中；现有用例一条不改就通过
