# T34 视频录制与异常收尾

归属：录制 record / 视频 record.video　　指派：opus　　依赖：T03、T12

照哪些画板：RecPick、RecPrep、RecPrepWindow、RecPrepScreen、RecCount、RecLive、RecPaused、RecMenu、RecMenuPaused、RecVideo、RecVideoDone、RecVideoBad、RecBars、RecAsk、RecBroke、RecUnsaved、RecSettings、RecSettingsFirst、RecSettingsPerm、BaseQuit「停止录屏并退出？」、BaseDialogs 的「正在录屏」「空间不足」「恢复没录完的视频？」

另注：两路声音默认关（以 RecPrep 为准）；视频本身不剪；首次两项都不勾；RecMenu 里灰掉的常用项不照做

背景：视频预览、倒计时、控制条、暂停续录、音画同步、MP4 输出与可恢复片段管理。

范围：Plugins/Record/Video 及对应测试。本卡只登记自身模块，不改其他插件或组件的内部实现、无关配置或设计标准。路径约定见[任务索引](README.md)。

需求范围：LIT-02 至 LIT-04、VID-01 至 VID-07、SES-01 至 SES-05。以本卡职责为界，协作插件的实现由对应卡负责。

完成标准（[功能需求文档](../spec.md) A11 A22 A33 A35）

- [ ] 四种音频组合各核验成片，5 秒录制加 3 秒暂停加 5 秒录制导出约 10 秒，检查十分钟音画偏移。
- [ ] 空间不足能另存或提示可恢复部分，不覆盖旧文件，关闭功能时可保存、放弃或取消。
- [ ] 本卡测试与宿主构建通过，记录验证环境与结果，未交付的协作模块用测试替身验证。
- [ ] 模拟慢编码、尺寸变化和磁盘耗尽，核对帧数和字节峰值、时间戳、停止响应与片段保留。
