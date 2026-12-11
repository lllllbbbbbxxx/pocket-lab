# 阶段 C — SwiftUI App 与模拟器验证

日期：2026-12-11。最低 iOS 17，实际工具链 Xcode 26.0.1、iPhone 17 Pro 模拟器（SDK 26.0；运行时报告 26.0.1 / 23A8464）。本阶段全部是模拟协议设备，不代表真实 BLE 或 StickS3 验收。

## 实现

- 设备页提供独立真实 / 模拟入口、扫描 / 停止、用户选择设备、连接 / 取消 / 断开、能力列表和明确错误。不会在真实模式失败后回退模拟。
- 屏幕页通过 `DeviceSession.sendText` / `clearDisplay` 等待设备 response；区分发送中、设备确认和失败。模式切换重置页面的本地结果；断线清除旧成功提示。
- 按键事件显示累计次数、手机接收时间、设备开机计时。
- 运动页使用收到的 `IMUSample` 画三轴 Charts 曲线；120 点窗口、默认目标 10 Hz、累计实收数、序号缺口、重复/乱序、实际窗口 / 全程频率。停止后保留统计，断线不自动续采。
- 控制台提供 Ping、能力门控的绘图 / 亮度 / 运行时内存示例、最多 300 条日志、清空与系统分享。
- UI 不直接使用 Core Bluetooth；由 `LabAppModel` 选择 Transport，协议与状态统一经过 LabCore。App 进入后台时断开并停止实验，返回前台手动恢复连接。

核心文件：`ios/PocketLab/{PocketLabApp,LabAppModel,DeviceView,ExperimentsView,ConsoleView}.swift`，`ios/PocketLab.xcodeproj`，`ios/PocketLabUITests/PocketLabUITests.swift`。

## 已执行构建与修复记录

| 记录 | 命令 / 结果 | 说明 |
|---|---|---|
| `ios-simulator-build-1.log` | generic simulator build，失败 | 沙箱不允许写 SwiftPM 缓存 / 连接模拟器服务；首次 shell 包装使用了 zsh 只读变量，包装退出 1，未可靠捕获 xcodebuild 自身退出码，日志明确依赖解析失败。 |
| `ios-simulator-build-2.log` / `.exit` | 同一构建获准访问工具链缓存，exit 0 | 实际 arm64 / x86_64 模拟器 App 构建成功。 |
| `ios-ui-tests-1.log` / `.exit` | test，exit 65 | 指定 arm64 设备时 App 仍构建 x86_64，SPM 产物架构不一致。修复 Debug `ONLY_ACTIVE_ARCH=YES`。 |
| `ios-ui-tests-2.log` / `.exit` | test，中断，exit 73 | Runner 启动等待约 180 秒，主动中断后结果收尾超时。未记为测试通过。后续启用模拟器本地 ad hoc 签名、关闭并行 Runner 并打开模拟器窗口后正常执行。 |
| `ios-ui-tests-3.log` / `.exit` | 实际执行 2 条，exit 65 | 状态行实际已 Ready（`ui-debug-state.png`），SwiftUI 合并 LabeledContent 导致测试定位子 Text 失败。为状态/计数添加明确 accessibility label/value，并精确断言 value；未降低 Ready 条件。 |
| `ios-ui-tests-4.log` / `.exit` | 实际执行 2 条，0 失败，exit 0 | 主流程 38.809 秒；无响应失败流程 17.150 秒。摘要 `ios-ui-tests-4-summary.json`，原始 bundle `.xcresult`。 |

最终源码追加验证：**PASS，exit 0**。`ios-ui-tests-final.log` / `.exit` / `ios-ui-tests-final-summary.json`：2 条用例、0 失败，55.053 秒；主流程 38.055 秒，超时失败流程 16.998 秒。最终原始结果 `ios-ui-tests-final.xcresult`。验收标准和固定样本未修改。

最终截图原件与导出清单：`ui-screenshots-final/manifest.json`；便于查看的原样副本：

- [运动采集（模拟）](ui-motion-mock.png)
- [控制台（模拟）](ui-console-mock.png)
- [无响应错误（模拟故障）](ui-timeout-mock.png)

这些截图全部来自真正运行的模拟器 XCTest，而非设计稿。

## 用例与边界

`testT01T05T11T12T13T14MockEndToEnd`：扫描并明确选择模拟设备 → 精确 Ready 断言 → 发送 Hello 等待文字确认 → 清屏确认 → 模拟 A 经协议回传、计数变为 1 → 开启 IMU、窗口 1…120 个实收样本 → 采集中发 Ping 并得到模拟往返测量 → 停止确认 → 主动断开后精确 Idle 断言。它验证这些固定场景在 UI 的贯通路径；超时重连次数、队列上限、停止后旧帧过滤等更完整边界由阶段 B 核心测试覆盖。

`testT06NoDeviceResponseShowsFailure`：使用 `--mock --mock-timeout`。device.info 握手正常，模拟设备解析执行 display.text 后丢弃响应；手机最终必须出现“失败”，且不能出现“成功”。模拟设备字节解析/执行由 MockTransport 完成，没有把 UI 直接设为成功。

H01–H03：**NOT RUN**。本机没有实际连接已签名 iPhone 和配套固件 StickS3。BLE 系统权限弹窗、真实分片、真实屏幕、实体按键、传感器频率、60 秒性能及运行时内存仍须实测。

## 可复现命令

从原工作目录执行：

```sh
xcodebuild -project PocketLab/ios/PocketLab.xcodeproj -scheme PocketLab \
  -destination 'platform=iOS Simulator,id=D405AC0E-32B3-4BED-873F-329FBDA9E689' \
  -derivedDataPath PocketLab/ios/.derivedData \
  -resultBundlePath PocketLab/docs/evidence/ios-ui-tests-local.xcresult \
  -parallel-testing-enabled NO test
```

模拟器 ID 替换为本机可用设备；结果路径必须尚不存在。UI 测试使用本地模拟器签名，不需要真实开发证书；不要给该测试命令增加 `CODE_SIGNING_ALLOWED=NO`。generic iPhoneOS 编译由阶段 D 单独记录，真实安装仍需用户自己的签名团队。

## UI 技能与视觉检查

应用 `ui-design` 的 UI-005/006（系统按钮与独立操作区域）、UI-007（异步状态必须等待实际结果）、UI-021（保留输入并显示可恢复错误）、UI-022（系统 List / Form 布局、可滚动、无屏幕尺寸常量）、UI-023（语义色、文字状态、明确可访问标签/数值、曲线轴名称与数值）。官方依据：[Apple Buttons](https://developer.apple.com/design/human-interface-guidelines/buttons)、[Swift Charts LineMark](https://developer.apple.com/documentation/charts/linemark)、[ShareLink](https://developer.apple.com/documentation/swiftui/sharelink)。

已查看第 4 轮导出的三张实际截图：运动曲线（26 个实收模拟样本与累计统计）、控制台（模拟 Ping 24.4ms，仅当次模拟结果）、超时失败（Hello 输入保留，红色失败文字明确）。白底、系统蓝、列表滚动和默认字号下无重叠。截图不能单独证明交互；上面的 XCTest 断言才是操作证据。深色/极大字号/横屏与 VoiceOver 完整人工走查尚未执行，不声称通过可访问性认证。
