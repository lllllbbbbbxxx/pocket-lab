# 阶段 B — 通信核心与模拟设备（实际执行）

2026-12-11，最终运行结束于 19:54:39（本机时间）。状态：PASS，仅指核心与模拟设备。**不是实际 iPhone ↔ StickS3 通信验收。**

## 实现与文件

- `packages/LabCore/Package.swift`：无第三方依赖，iOS 17 / macOS 14；Foundation + Observation。
- `Sources/LabCore/Protocol.swift`：JSON 消息、2-byte BE 帧、最大 1024-byte 消息、有界重组、UTF-8/字段/版本检查、2 秒半帧超时。
- `Transport.swift`：纯字节接口、固定 GATT UUID、带 generation 的事件。
- `DeviceSession.swift`：MainActor 单一状态所有者；握手/能力检查、唯一请求 ID、最多 8 条串行队列、3 秒超时/取消、旧连接隔离、1/2/4 秒有限重连、300 条日志、120 点滑窗。
- `MockTransport.swift`：真实消费帧字节并执行屏幕/图元/IMU 指令，再编码回包；默认 20-byte 通知分片；可注入无响应、连接失败、延迟连接/响应/写入完成、旧帧、断线及权限状态。自动模拟流明确属于 Mock。
- `Tests/LabCoreTests/{ProtocolTests,SessionTests}.swift`：固定样本与确定性时钟/事件测试。

## 可复现命令与实际结果

从 `PocketLab/` 运行：

```sh
cd packages/LabCore
CLANG_MODULE_CACHE_PATH=/tmp/pocketlab-clang-cache swift test \
  --scratch-path /tmp/pocketlab-core-build \
  --cache-path /tmp/pocketlab-swiftpm-cache --disable-sandbox
```

退出码 **0**。XCTest 实际执行 **22 tests, 0 failures**；最终日志：`docs/evidence/core-tests-final.log`。构建 2.26 秒，测试 0.133 秒（本次机器实测，不是性能承诺）。末尾 Swift Testing 的 `0 tests` 来自独立测试运行器；本项目测试使用 XCTest，不能把末尾那一行当作未执行测试。

前次基础实现曾执行 19 项测试，全部通过，日志 `core-tests.log`。随后增加完整 RX JSON 日志、采样统计、ID 边界及静默采样率测试，再运行上面的最终 22 项。最初默认 Swift 模块缓存因沙箱不可写失败；改为 `/tmp` 显式缓存后构建成功。测试源码创建前的构建探测提示 `no tests found`，不计为测试通过。

## 固定验收映射

| ID | 实际测试函数（均通过） | 验证范围 |
|---|---|---|
| T01 | `testT01ReadyOnlyAfterHandshakeAndCapabilities` | 未收到握手回包时不 Ready；能力不兼容拒绝 |
| T02 | `testT02UnavailableAndFiniteScan` | 模拟关蓝牙/拒绝授权/不支持及 10 秒扫描结束；系统行为 NOT RUN |
| T03 | `testT03CancelConnectingIgnoresLateCallbacks` | 连接取消后的旧回调不能进入 Ready |
| T04 | `testT04UnexpectedDisconnectFailsRequestAndRehandshakesWithoutReplay`, `testT04FiniteOneTwoFourSecondRetriesAndPhaseTimeout` | 在途失败、采集中断、重新握手、不重放、1/2/4 秒后穷尽、连接超时 |
| T05 | `testT05ActiveDisconnectAndBackgroundNeverReconnect` | 主动断开/后台不重连 |
| T06 | `testT06NoResponseTimesOutNotSuccess` | 虚拟外设已执行但丢回复，手机仍等待并超时失败 |
| T07 | `testT07DuplicateUnknownAndExpiredResponsesDoNotMatchNewRequest` | 错误 ID/重复/迟到不会匹配新请求 |
| T08 | `testT08T15FixedBytesEverySplitAndConcatenation` | 7 个固定二进制文件的每一切分点、逐字节 UTF-8、合并多帧 |
| T09 | `testT09InvalidLengthJSONVersionUTF8AndTimeoutReset`, `testT09MaximumFrameIsBounded`, `testT09BadFrameAndHalfFrameTimeoutCloseSession` | 长度 0/1025/65535、坏 JSON/UTF-8/版本、1024-byte 边界、半帧清理及断链 |
| T10 | `testT10OldFramesCannotPolluteNewConnection` | 旧连接残余半帧/整帧/回调被隔离 |
| T11 | `testT11ScreenPingPrimitivesAndRejectedText` | 消费协议后的屏幕文字/颜色/清屏、ping、图元、亮度、非 ASCII 拒绝；成功文字清除旧图元；空参数指令拒绝额外 payload |
| T12 | `testT12ButtonTimeCountAndBoundedLogs` | 按键类型、设备时间、本机接收时间、次数、日志及事件列表界限 |
| T13 | `testT13IMUUsesReceivedDataBoundedWindowAndIgnoresStoppedStream` | 150 个显式输入样本、120 点窗口、实际频率、停止/旧 stream 隔离 |
| T14 | `testT14ConcurrentCommandsWithIMUQueueBoundedAndOrdered` | IMU 同时 8 请求，第 9 条拒绝，ID 唯一、响应不串线 |
| T15（Swift 侧） | `testT08T15FixedBytesEverySplitAndConcatenation` | 直接读取冻结 `.bin` 与 `v1.json`、核对 frame_hex、语义及编码往返；固件侧结果见阶段 D |

额外通过：

- `testResponseBeforeWriteCompletionDoesNotStartNextFrame`：设备回复比最后一片写入 ACK 更早到达时，先等 transport.send 完成再发下一条，避免帧交错。
- `testCancellationQueuedAndDuringWrite`：取消排队请求；写入未完成时取消会关闭会话，避免残留半帧。
- `testSampleSequenceGapsDuplicatesAndExportedTotals`：首末已收到样本之间的序号缺口、重复/乱序与导出累计指标。缺口不是已知的全链路总丢包数，无法推断首个样本之前或最后一个样本之后是否丢失。
- `testSamplingRateIncludesSilenceAndFreezesOnStopAndDisconnect`：采集静默时分母继续增长，10 个样本后长时间未收到数据会让累计实率下降；停止/中断后冻结统计。不会仅用最后收到样本的时间伪造仍有 10Hz。
- `testRequestIDPrintableASCIIBoundaries`：1…64 可打印 ASCII（含空格），拒绝空、控制字符、非 ASCII 和超长。

## 指标含义与限制

`totalSampleCount` / `missingSampleCount` / `duplicateOrOutOfOrderSampleCount` / `samplingElapsed` / `totalReceivedSampleRate` 属于最近一次 IMU 实验；开始新实验清零，停止后保留。`receivedSampleRate` 仅反映 120 点窗口中实际接收间隔，累计实率用于长时间测试。`errorCount` 与按键计数属于当前 Session 对象生命周期。日志最多 300 条，导出头单独保留累计指标。ping 使用同一主机单调时钟测 RTT，不与设备 uptime 相减。

H01–H03：**NOT RUN**。没有进行蓝牙系统权限实测、真实 GATT 交互、实际传感器/屏幕执行、手机签名安装、固件烧录或运行时内存测量。

## 最后语义一致性修正（19:54:39 已复测）

只修正 Mock 与已实现固件的两个差异，未改冻结验收或样本：`display.text` 成功后清除旧图元，匹配固件先填充黑底；`device.info` / `ping` / `display.clear` / `imu.stop` 要求空 payload，额外字段返回 `invalid_payload` 且不执行。固件 `LabProtocol.cpp:decodeRequest` 的 `emptyObject` 已核对；Mock 不宣传 `device.memory` 能力，因此仍返回 `unsupported_command`，不会伪造内存。

在原 T11 函数增加拒绝操作不得改变屏幕/采集、合法新文字清除图元等断言，随后仅重跑一次核心测试：22 tests、0 failures、exit 0；上述最终日志已更新。UI 正常指令参数未改变，无需修改 UI 验收断言。
