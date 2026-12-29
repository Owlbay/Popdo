# T04 发版脚本：核对体积与模型附件

指派：sonnet　　依赖：T03

背景：规格第 7 节。这次超限没有被脚本拦下；模型附件不对时，用户的公式就用不了。

范围：

- `Packages/Toolkit/Tests/ReleaseTool/` 与 `ReleaseToolTests/`：`check` 加一条，`Popdo.app` 内文件的字节合计超过 35 MiB 就不通过，写出实际大小。`scripts/release/check.sh` 只是调用它，不用改。
- 新增 `scripts/release/check-model.sh`：不用登录，从固定地址下载两个权重到临时目录，与 `Tests/OCRFormulaTests/Weights/` 逐字节比对。只读，不上传。
- `scripts/release/README.md`：加「发布模型」一节，写明先批准再上传、附件发布后不改不删、上传时改名，以及每次发应用前先跑 `check-model.sh`。
- 不许碰：`pack.sh`、`make-key`、应用代码。
- **不上传、不建发布**：这一步要用户批准，由主会话出草稿。

完成标准：

- [ ] `make test T=ReleaseToolTests` 通过，含新测试：超过 35 MiB 的假应用包不通过，正常的通过
- [ ] 附件还没发布时，`check-model.sh` 非零退出，并说明哪个文件下载不了
- [ ] `zsh -n scripts/release/check-model.sh` 通过
