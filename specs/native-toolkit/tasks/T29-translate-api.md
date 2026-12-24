# T29 专用翻译接口与 DeepL

归属：翻译 translate / 翻译接口 translate.api　　指派：opus　　依赖：T14、T26

照哪些画板：LangTransBad、LangConfirm（DeepL）、LangAddForms、LangStatesTrans

另注：超时文案按是否收费分两句

背景：独立翻译插件，共用双语面板，定义厂商语种、认证、体积检查与错误反馈，接入 DeepL。

范围：Plugins/Translate/API/Core、Plugins/Translate/API/DeepL 及相应测试。只改本卡负责的功能及登记，不修改其他服务和设计标准。参照[任务索引](README.md)。

需求范围：CTL-07、MOD-05、API-01 至 API-03、TRN-01 至 TRN-03、SVC-01 至 SVC-06。以本卡职责为界，协作插件的实现由对应卡负责。

完成标准（[功能需求文档](../spec.md) A17 A21 A32 A39）

- [ ] 验证套餐域名、请求体边界和可选源语言，不要求模型名，未确认时零外发。
- [ ] 关闭 API 插件不影响其他引擎，重定向和错误不触发额外请求。
- [ ] 本卡测试和宿主构建通过，测试不使用私人数据或真实密钥。
- [ ] 厂商接口和 DeepL 适配器分属不同目标。移除适配器后测试厂商仍可在通用面板使用。
- [ ] 只提供本适配器的协议、鉴权与响应处理。通过公共外接服务执行模拟请求，禁止独立发送、自动重试或更换目的地。
