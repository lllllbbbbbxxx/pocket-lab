# 架构：手机负责组合，设备负责硬件

Pocket Lab 的四层是为了能单独理解和测试，不是为了增加文件数量。核心只有一个 Swift Package；界面和蓝牙适配器在同一个 App target；固件是独立 PlatformIO 工程。没有云端、数据库框架、插件注册器或脚本引擎。

```mermaid
flowchart LR
    UI[SwiftUI 页面] --> S[DeviceSession 会话]
    S --> P[Protocol 编码与分帧]
    P --> T{LabTransport}
    T --> B[CoreBluetoothTransport]
    T --> M[MockTransport]
    B <-->|实际 BLE 字节| F[StickS3 通用固件]
    M <-->|同格式字节| V[模拟硬件状态]
    F --> H[屏幕 / 按键 / BMI270]
```

所有手机共享状态由 MainActor 串行拥有。UI 发起异步操作后等待 Session 返回，期间系统仍可接收 BLE 通知和刷新曲线。Core Bluetooth 也把回调放在主队列；不把 UIKit/SwiftUI 或 CBPeripheral 暴露给 LabCore。

`Protocol` 不认识蓝牙。它只认“两字节长度 + JSON”，所以可以在 Mac 上把一条消息逐字节喂入测试。`Transport` 不决定屏幕操作是否成功：写入 ACK 只表示 BLE 接收了字节；Session 必须等设备发来的相同 request id 响应。模拟设备也必须解析字节、执行模拟硬件操作、再编码回包，不能直接修改 UI 成功状态。

每次连接都有 generation。取消或断线会切换代号、清空半帧、失败所有未完成请求。迟到的数据、旧连接回调与过期响应只能被丢弃或记录，不能让新连接错误变成 Ready。真实 BLE 适配器每轮使用新的 CentralManager 与不可变代号的 peripheral delegate，再由 Session 二次校验。

固件主循环负责协议执行、屏幕、按键与采样，BLE 回调只传递有界数据/状态。每次 `device.info` 告诉手机真实支持的 command/event。比如 IMU 没有成功初始化，就不宣传运动能力；手机据此禁用不支持的操作。

固件没有“番茄钟应用”“水平仪应用”“快捷键应用”等独立业务模块。手机未来可以用计时 + display.text 做计时器，用 IMU + display.line 做简单仪表；这些玩法复用同一套固件指令。本期仅保留新增 command 和 capabilities 的扩展空间，不实施脚本执行或可视化规则编辑器。

资源明确有上限：JSON 1024 bytes、帧 1026 bytes、请求/固件输出队列 8、手机日志 300、曲线 120。拥塞时丢整条传感器事件并计数，不能把半帧拼到下一条消息。v1 默认 10 Hz，优先可读与可测试；真实吞吐和运行内存要在硬件验收中测量。

官方参考：[Core Bluetooth Central](https://developer.apple.com/documentation/corebluetooth/cbcentralmanager)、[Peripheral / characteristic 写入与通知](https://developer.apple.com/documentation/corebluetooth/cbperipheral)、[StickS3 板级配置](https://docs.m5stack.com/en/core/StickS3)。
