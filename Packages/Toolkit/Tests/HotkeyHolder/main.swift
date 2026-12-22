import Carbon.HIToolbox

// 参数为键码，修饰键固定为 ⌃⌥⇧⌘。独占注册后把系统返回值写到标准输出，一直占到标准输入关闭；测试进程异常退出时输入也会关闭，不会留下它。
// 直接调用系统接口而不用 CarbonHotkeys，两边才不会一起错。
var reference: EventHotKeyRef?
let status = RegisterEventHotKey(UInt32(CommandLine.arguments[1])!, UInt32(controlKey | optionKey | shiftKey | cmdKey),
                                 EventHotKeyID(signature: 0x5445_5354, id: 1), GetApplicationEventTarget(), OptionBits(kEventHotKeyExclusive), &reference)
print(status)
fflush(stdout)
while readLine() != nil {}
