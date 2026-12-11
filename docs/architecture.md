# 架构：手机负责组合，设备负责硬件

Pocket Lab 面向硬件初学者，是本地优先的随身创意实验室。StickS3 是第一种设备，后续硬件提供各自的一组能力；功能积木把能力组织成用户能理解的动作和事件。无需 AI、云服务或付费 API 才能完成实验。

核心仍只有一个 Swift Package；界面和蓝牙适配器在同一个 App target；固件是独立 PlatformIO 工程。分层为了能单独理解和测试，不是为了增加文件数量。没有云端、数据库框架或脚本引擎。

## 已发布基线的结构

以下结构对应 `v0.1.0-ble-baseline`，保留作为已验证通信链路的说明。逐项审查和原始代码位置见 [架构审查](architecture-review-20261212.md)。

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

## 用户确认的长期原则与本次目标

```mermaid
flowchart TD
    UI[Presentation：设备 / 实验 / 控制台] --> R[DeviceRegistry：按稳定 ID 查找设备]
    UI --> B[BlockExecutor：明确目标的功能调用]
    B --> C[Capability：可选能力、参数限制]
    C --> A[DeviceAdapter：能力调用与设备事件]
    A --> S[StickS3Adapter]
    A --> E[MockEInkAdapter]
    S --> D[既有 DeviceSession + Protocol]
    D --> T[既有 LabTransport]
    T --> BLE[CoreBluetoothTransport]
    T --> Mock[MockTransport]
    E --> Ink[独立 MockEInkDevice 虚拟后端]
```

- **用户交互层**统一管理设备、探索能力和实验。通用页面读取能力及约束、执行功能积木，不持有 StickS3 的 `DeviceSession`，不拼接固件指令。设备专属诊断可以由适配器声明，但不能成为通用页面的基础。
- **功能积木层**定义 ID、名称、描述、分类、Trigger / Condition / Action / Data 类型、输入输出、能力要求、执行位置、限制和结果/错误。执行必须指定设备 ID；不根据硬件型号分支。本期只定义已使用的功能，不实现完整编辑器或规则运行器。
- **能力层**描述硬件确实支持什么，以及编码、字节数、尺寸、色彩、刷新速度、采样率等限制。能力可缺省，同一类能力的子操作也可不同；有显示屏不代表支持任意颜色、清屏或快速刷新。未来 Audio / Camera / Power / Sensor 等按真实需求增加，不建立空壳。
- **适配层**将通用操作变成设备协议，并解释回包和错误。每个适配器固定一个设备身份，独占自己的连接资源。`StickS3Adapter` 复用已验证会话；`MockEInkAdapter` 独立实现文字设备，不要求假装支持 StickS3 的握手指令。
- **通信层**负责实际传输。BLE 继续沿用现有实现。未来 HTTP / Wi-Fi / MQTT 适配器可拥有自己的传输客户端，不必伪装成 BLE，也不必修改现有 StickS3 生产实现。

同型号的两台设备必须拥有不同 ID。注册表负责查找，界面选择只是当前展示目标，不能隐式改变已经发起的异步调用。每台设备分别持有状态、能力和数据；事件与日志在接收时绑定设备 ID、连接代号及模拟标记，历史来源不能随重连被重新标记。

未连接、不支持、参数越界、刷新未完成和执行失败必须返回明确状态。成功只由目标设备/虚拟后端的完成确认产生。墨水屏的慢刷新不等于点击发送后就成功；断开时取消旧任务，迟到结果不能污染新连接。

固件继续只提供基础硬件能力；组合、分析、存储和作品管理优先放在手机。未来允许某些设备提供脚本或离线运行，但不强制统一固件。当前任务不烧录、不改分区、不替换通信方案。

## 验证与变更约束

新增架构标准见 [多设备验收](../specs/device-architecture-acceptance.md)，具体接口与追加测试见 [API 契约](../specs/device-architecture-api.md)。正式实现前将旧测试、新测试及受保护代码 SHA-256 写入 `specs/DEVICE-ARCHITECTURE-FROZEN.sha256`。旧协议、硬件验收和测试预期不能为通过新测试而降低。

MockEInkDevice 只证明软件可以接入另一类能力组合。其尺寸、UTF-8 支持、黑白颜色和刷新间隔是测试配置，不是任何真实墨水屏兼容声明。原 BLE 核心测试通过也不能替代修改后 iPhone App 的真机回归；未重跑项目写为 NOT RUN。

实现与验证结果单独记录，保留基线和本次变更的区别。新增设备/积木时须遵守根目录 [AGENTS.md](../AGENTS.md)，按 [版本管理规则](version-control.md) 分阶段提交，不积累大量未提交改动，不提交签名凭据、完整硬件备份或设备隐私日志。
