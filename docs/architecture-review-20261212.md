# 实际架构审查与最小调整

审查基线：[348f2e5](https://github.com/lllllbbbbbxxx/pocket-lab/commit/348f2e50226d57cb30e7a60f2ddfc67aa25be33e)，对应 `v0.1.0-ble-baseline`。下列行号指该基线，后续文件修改不会改变该链接的证据。先完成此审查及测试冻结，再实施生产调整。

## 当前实际架构

```mermaid
flowchart TD
  App[LabAppModel 单一当前会话] --> UI[Device / Experiments / Console]
  UI -->|协议字符串与业务方法| S[DeviceSession]
  S --> P[FrameCodec / FrameDecoder]
  S --> T[LabTransport]
  T --> B[CoreBluetoothTransport]
  T --> M[MockTransport 固定 StickS3]
  B --> F[StickS3 通用固件]
```

现有架构已经分离字节传输、分帧和界面，通信状态机也有隔离旧连接回调的 generation。问题集中在“把第一种设备的功能当成所有设备的功能”，无需推翻通信核心。

## 八项审查

所有路径相对仓库根；源码可在上述固定 commit 查看。

| 问题 | 实际证据 | 判断及最小处理 |
|---|---|---|
| 1. 通用页直接依赖具体实现？ | `ios/PocketLab/ExperimentsView.swift:5–6,32–34,99–109` 直接接收 DeviceSession/MockTransport，始终渲染显示/按键/运动并提到 StickS3；`DeviceView.swift:12` 固定产品文案 | 存在。通用页改为读取目标适配器能力；模拟按钮变成可选诊断动作 |
| 2. 功能模块调用专属指令？ | `ConsoleView.swift:12–24,60` 写死 display.pixel/line/rect/brightness、device.memory 及 JSON；`ExperimentsView.swift:69,77,134–137` 直接调 Session 的文字/IMU方法 | 当前没有积木层。新增统一显示文字块；协议示例移入 StickS3 适配器，UI仅渲染描述及结果 |
| 3. 通信、状态、业务耦合？ | `DeviceSession.swift:33,136–201` 为队列/传输，`:203–229,299–324` 同时含显示/按键/IMU语义；`Transport.swift:19–26` 已是纯字节接口 | 部分耦合但已有可用边界。把 Session 作为 StickS3Adapter 内部兼容实现，不重写状态机 |
| 4. 全局唯一设备假设？ | `LabAppModel.swift:8–10,18–33` 只有一个 session/mock，切换会断开旧连接；`PocketLabApp.swift:15,24,35–36` 所有页和后台只作用此对象 | App 层存在。Session 本身不是静态单例，一个实例一个设备仍正确；新增轻量注册表及明确选中ID |
| 5. 事件能区分来源？ | `Models.swift:55–80` LogEntry/IMUSample/ButtonEvent 无设备ID；`DeviceSession.swift:336–350` 断线保留历史；`:87–90` 能切换目标 | 不能安全混合。新设备层事件封装固定设备ID+generation+模拟来源；每适配器独占会话，不按当前选中项重标旧事件 |
| 6. 新硬件要改哪些文件？ | `DeviceSession.swift:268–272` 握手强制button.pressed；`MockTransport.swift:128–150` 固定StickS3能力与尺寸；UI上述固定区块 | 当前需触碰多处并可能破坏旧契约。改后新增能力兼容Adapter及接入构造即可，通用块/StickS3生产实现无需改动 |
| 7. 支持其他通信方式？ | `Transport.swift:20–26` 不暴露CoreBluetooth对象，但包含扫描及蓝牙不可用状态；`CoreBluetoothTransport.swift:23–25,86,134` 正确承接GATT细节 | 当前传输接口偏BLE，但足以保留。新DeviceAdapter边界不要求BLE，虚拟EInk不走LabTransport；未来HTTP适配器可使用自身传输，不先建空壳 |
| 8. 是否过度抽象？ | 一个LabCore包、一个App、独立固件；无积木解释器/数据库/云端 | 当前没有过度抽象。本轮仍一个包，只添加实际被两种设备使用的能力/适配/注册/块模型，不引入全套插件框架 |

另一个硬件差异：`DeviceSession.swift:277` 只保存命令列表，丢弃显示尺寸；`ExperimentsView.swift:18,55,92,124` 写死颜色、ASCII160与1–20Hz。新能力描述必须保留这些限制，并让虚拟墨水屏使用不同的编码/颜色/尺寸/刷新约束，不能伪装成另一台StickS3。

## 建议目标架构

```mermaid
flowchart TD
  UI[原生通用界面：明确目标设备] --> R[DeviceRegistry 每台设备独立身份/状态]
  UI --> E[BlockExecutor 功能积木]
  E --> C[能力与参数校验]
  C --> A[DeviceAdapter]
  A --> S[StickS3Adapter]
  A --> K[MockEInkAdapter]
  S --> OLD[保留 DeviceSession / Protocol]
  OLD --> T[现有 BLE Transport 或 StickS3 MockTransport]
  K --> MOCK[MockEInkDevice 虚拟显示与刷新确认]
```

C++固件、冻结协议、BLE实现不动。未来真实墨水屏Adapter可以换成其厂商HTTP/BLE协议，不必复制StickS3 Session。通用块只认识“对目标设备显示文字”，不认识型号。当前不实现完整积木编辑器，也不宣称已经支持多台真实BLE同时在线。

## 现有功能核对

代码及既有实测支持英文显示、清屏、A/B事件、三轴加速度采集、Ping及诊断。`firmware/sticks3/src/main.cpp:174–179` 输出 `ax/ay/az`、单位g；App曲线标为加速度。当前没有独立姿态角输出的源码/验收证据，本轮不把加速度重命名为角度，也不删除任何实际存在的能力。

## 本轮调整边界

保留原ProtocolTests、SessionTests、原UITests及冻结fixtures；新增独立架构测试及UI测试后先记录SHA。结果、修改文件和新增设备指南在完成实现后补充；真实设备回归与MockEInk验证分开记录。
