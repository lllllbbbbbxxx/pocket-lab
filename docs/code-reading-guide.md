# 初学者代码阅读指南

先运行模拟模式，再沿着一次操作阅读，比从第一行通读所有文件更容易。下面路径均相对于 `PocketLab/`。建议先开三个窗口：Xcode 中的 App、控制台日志、对应源文件。原来的鼠标项目在上一级，不需要先学会它。

## 先认清入口，再读原来的通信核心

| 角色 | 主要文件 | 它回答的问题 |
|---|---|---|
| 页面 | `ios/PocketLab/ExperimentsView.swift`、`DeviceView.swift`、`ConsoleView.swift` | 用户看到什么、可以点什么？ |
| 作品界面 | `ios/PocketLab/CreationsView.swift` | 怎样选触发、添加动作并组成一份作品定义？ |
| 作品运行 | `packages/LabCore/Sources/LabCore/Creations.swift` | 怎样匹配新事件、顺序执行动作、停止和保留部分失败？ |
| 功能积木与目标 | `packages/LabCore/Sources/LabCore/Blocks.swift` | 对哪台设备做什么，是否满足所需能力？ |
| 能力与来源 | `packages/LabCore/Sources/LabCore/DeviceArchitecture.swift` | 支持哪些功能，有什么参数限制，事件来自哪台设备？ |
| 设备适配 | `packages/LabCore/Sources/LabCore/StickS3Adapter.swift`、`MockEInkAdapter.swift` | 通用动作怎样变为这台设备的操作？ |
| 会话 | `packages/LabCore/Sources/LabCore/DeviceSession.swift` | 现在能发指令吗、回的是哪一条、超时怎么办？ |
| 协议 | `packages/LabCore/Sources/LabCore/Protocol.swift` | 一段字节怎么还原成一条消息？ |
| 传输 | `ios/PocketLab/CoreBluetoothTransport.swift`、`packages/LabCore/Sources/LabCore/MockTransport.swift` | 字节怎样到达另一端？ |
| 设备执行 | `firmware/sticks3/src/main.cpp`、`src/LabProtocol.cpp` | 收到通用指令后，如何真正操作硬件？ |

先在设备页尝试 StickS3 模拟设备和 Mock E-Ink：同一个“显示文字”动作在两种设备上都存在，但墨水屏没有按键和运动区块。打开 `DeviceArchitecture.swift` 看可选能力，再看 `Blocks.swift` 里明确的 `targetID`，就能理解为什么不需要按型号写一大串判断。

接着看 `specs/protocol-v1.md` 中 StickS3 Hello 的 request / response。`id` 像快递单号：请求带着它出发，响应带着同一个号码回来。按钮和运动是设备主动发出的 event，不是某个按钮请求的 response。

## 路径一：点“发送 Hello”以后发生了什么

1. `ExperimentsView` 的发送按钮保留此次目标 ID 和输入，显示等待状态后调用 `BlockExecutor.execute(.displayText, targetID:..., input:...)`。成功文字出现在 await 返回之后，失败走 catch。切换设备只改变展示目标，不改变已发出的请求。
2. `BlockExecutor` 查 Registry、就绪状态和目标能力约束，把操作交给该设备 Adapter。StickS3 路径进入 `StickS3Adapter`，继续调用原 `DeviceSession.sendText`，转为 `display.text` 与 payload。`request` 检查 Ready、设备能力、队列容量，为请求分配唯一 id 并排队。请求的完成结果通过 continuation 留待稍后返回。
3. `DeviceSession.pump` 取出下一条请求，用 `FrameCodec.encode` 生成完整帧，再调用 `transport.send`。这里仍不知道设备是真实的还是模拟的。
4. 真实模式进入 `CoreBluetoothTransport.send` → `writeNextChunk`。每片大小取自系统 `maximumWriteValueLength`，上一片的 `didWrite` 到来后才写下一片。BLE 写入确认不等于屏幕执行确认。
5. 设备端 `main.cpp` 的 `RXCallbacks.onWrite` 把收到的片段放入有界队列；`loop` 调用生产 `FrameDecoder.feed`，拼出完整消息后交给 `executeMessage`。`LabProtocol.cpp` 的 `decodeRequest` 检查命令和参数，然后 `executeMessage` 调用 `M5.Display.print`。显示 API 执行后才通过 `send(response(...))` 排队响应。
6. `pumpNotifications` 把响应分片发回。手机的 `PeripheralCallbacks.didUpdateValueFor` → `CoreBluetoothTransport.received` → `DeviceSession.receive` → `handle` 按 id 找到在途请求。`complete` / `finishActive` 完成 continuation，最初等待的 UI 才能显示成功。

StickS3 模拟模式在第 4 步走 `MockTransport.send`。它也使用帧解码与命令执行，更新自己的屏幕状态，然后编码 response 经 onEvent 返回；不调用页面的成功方法。因此同一套 Session 超时和匹配测试对两种传输都有效，但 mock 不证明 LCD 或射频能工作。

Mock E-Ink 在第 2 步走自己的 `MockEInkAdapter` 和 `MockEInkDevice`，不走 StickS3 Session。虚拟后端先接收刷新请求，确认完成后才改变显示内容并返回。它展示了“能力相同，但设备协议和速度不同”的接入方式；不是一个已支持真实墨水屏的驱动。

**自己复现：** StickS3 模拟设备连接后发送 Hello，在控制台找到 TX request 的 id，再找同 id 的 RX response。它发送中文会明确失败，因为现有固件只保证 ASCII；Mock E-Ink 的软件配置则允许 UTF-8 中文，且只能选黑白。运行 UI 测试中的超时场景，观察始终没有“设备已确认”。

## 路径二：摇晃 StickS3，曲线如何变化

1. 点开始采集通过 `.startAcceleration` 积木进入目标 Adapter，最终调用原 `DeviceSession.startIMU(hz:)`。固件 `executeMessage` 接收 `imu.start`，记录目标周期，把本次 request id 作为 `stream` 返回。
2. 固件 `pollIMU` 按目标间隔读取 `M5.Imu.update` / `getImuData`。只有真的拿到新加速度样本，才构造带三轴、单位 g、seq、device_ms、stream 的 `imu.sample`。它不计算姿态业务，也不造样本填满目标频率。
3. 事件仍经过相同通知分片和手机帧解码。`DeviceSession.handle` 确认当前正在采集、stream 相符、数据有限且单位正确，再记录手机收到这一刻的时间。设备时间是开机后的计时，不能直接与手机日历时间相减求延迟。
4. Session 累计样本与序号缺口，只保留最近 120 个点。Adapter 暴露通用 `MotionSnapshot` 给页面，Swift Charts 画出三轴曲线；来源事件同时固定设备 ID 和连接代号。全程统计独立于显示窗口保留。这里是加速度 ax/ay/az，单位 g，不是姿态角度。
5. `stopIMU` 先关闭手机接收门，再发送停止指令。固件停止采样并丢掉尚未开始发送的旧样本；已经发了一部分的帧先完整发送，避免破坏字节流。手机即使迟收旧 stream，也不会继续更新停止的曲线。

**自己复现：** 模拟模式开始采集，等计数增加后停止，确认计数和曲线保持不变。实机以后按 `docs/hardware-acceptance.md` 连续记录 60 秒；约 600 个点只是目标估计，不可写成实测结果。

## 路径三：设备断线后，谁决定重连

1. 系统发现真实 BLE 断开，调用 `CoreBluetoothTransport.centralManager(_:didDisconnectPeripheral:error:)`。它清理底层写入并上报 `.disconnected`，不直接操作页面。
2. `DeviceSession.receive` 核对 generation。属于当前连接才进入 `failLink`；`clearLink` 先更换代号，再清空半帧、取消所有未完成请求、停止实验。
3. `failLink` 根据是否用户主动断开、是否前台、是否还有重试额度决定下一步。`tick` 到达 1/2/4 秒退避时调用 `beginConnection`。最多三次尝试，每次都重新发现服务、订阅、执行 `handshake`。成功后不恢复旧实验。
4. Session 改变可观察的 state，Adapter 对外提供该状态，`DeviceView` 和其他页面刷新。UI 不再另写一套重连状态机。
5. 用户点断开走 `DeviceSession.disconnect`，设置主动断开的标记，取消重试。进入后台也停止会话。迟到的旧连接成功回调不能把页面改成 Ready。

**自己复现：** 核心测试使用 MockTransport 的故障注入和手动时钟，能瞬间走完三轮重试，无需真的等待 7 秒。真实断电试验仍需独立执行 H02；不要把单元测试名称当成真机结果。

## 路径四：按 A，为什么能执行一串动作

先按 [作品指南](creations-v02.md) 从空白草稿搭出 Hello，再搭出计数器，然后按以下顺序阅读：

1. `CreationsView` 把菜单、输入框和动作顺序转换成 `CreationDefinition`，交给 AppModel 持有的唯一 `CreationRunner`。页面不拼 `display.text`，也不自己监听 BLE。
2. `CreationTemplates` 只有 Hello 和计数器两份定义数据。把示例名称改掉不会改变执行逻辑；测试还用两个计数动作和文字前缀验证任意合法列表按顺序解释。
3. `CreationRunner.start` 校验目标和动作、取消旧运行并等待其清理，然后订阅 Adapter 新事件。它记录运行 ID 和连接代号，避免旧请求迟到后污染新作品。
4. `.buttonPressed` 匹配来源、连接代号、按键及序号，才排入有界触发队列。一个 worker 顺序调用 `BlockExecutor`；不用 Session 按键累计值替代作品计数。
5. `.incrementCounter` 在手机端改变本次 `CreationContext`；下一步 `.displayText` 从当前计数得到文字，再走与手动 Hello 完全相同的能力核验、Adapter 和设备确认路径。
6. 看运行器的停止和错误处理：为什么显示失败时“手机计数”可能已经是 1，但“完整完成”仍是 0；为什么停止必须取消排队并核对运行 ID，而不只是把按钮文字改成“已停止”。

然后读独立 `CreationTests.swift`：第 04 项验证通用组合、第 07 项验证部分失败、第 08 项在异步清理中停止/切换/取消、第 10/11 项验证队列与拥塞，第 14 项验证完整 350 个订阅事件。旧测试继续保留，可对比理解“既有通信正确”与“上层组合正确”是两种不同保证。

再读两份很短的补充测试：`CreationReentrancyTests` 验证通知回调里主动断开后，连接过程不能继续宣布成功；`CreationObservationTests` 验证没有新事件时读取日志不会修改可观察历史，但真正的新按键仍会通知。即使向数组追加空数组，也可能触发SwiftUI观察更新；读页面数据的路径应避免这种多余写入。

## 三段适合亲自读的小代码

第一段，在 `Protocol.swift / FrameDecoder.feed` 中看长度头：

```swift
let length = Int(bytes[bytes.startIndex]) * 256
    + Int(bytes[bytes.startIndex + 1])
```

这是“大端两字节长度”。例如 `00 64` 表示后面有 100 字节。注意它计算 UTF-8 字节数而非字符数；一个中文字符可能占多个字节。测试会在每个位置切断同一帧，验证解析器不依赖蓝牙分片位置。

第二段，在 `DeviceSession.handle` 看响应匹配：

```swift
guard let active, active.message.id == message.id,
      active.response == nil else {
    // 记录重复、未知或过期响应，不完成其他请求。
    return
}
```

异步通信的消息可能晚到或重复。这里不是“下一个响应完成下一个请求”，而是严格核对单号。继续读 Pending 的 `sendFinished` 和 `response`：设备响应甚至可能比最后一个 BLE 写入回调更早到达，代码必须两者都处理好，才能安全启动下一条写入。

第三段，在 `DeviceSession.clearLink` 看执行顺序：

```swift
generation &+= 1
decoder.reset()
```

先换代号，随后清理连接。即使清理期间底层又回调一次，也已经是旧代号。它展示了“取消操作以后，之前发出去的事情未必立刻停止”；我们除了发出取消，还要防止迟到结果影响当前状态。

## 建议练习顺序

先运行 README 的核心测试，挑 T08 的分片测试下断点，观察缓冲增长；再读 T06 的超时和 T07 的 id 匹配；最后读 T04/T10 的重连与旧代号。可以新增测试，比如两个请求排队时取消第二个。不要为了让测试变绿修改 `specs/FROZEN.sha256` 或固定样本；若发现契约错误，另写勘误并保留原版。

接着读 `DeviceArchitectureTests`：第 02 项比较同一显示积木的两个后端，第 07/08 项检查同型号设备和重连来源，第 09/10 项检查刷新等待与取消。测试里的可控后端允许停在“已经发送但尚未完成”，不靠真实等待碰运气。

要加新玩法，先尝试只改手机，组合现有功能积木和来源明确的事件。只有硬件缺少真正的新基础能力时，才增加对应 Adapter 能力、固件 command 和两端契约测试；其他设备不必更新固件。接入另一种硬件的具体步骤见 [接入指南](adding-device.md)。
