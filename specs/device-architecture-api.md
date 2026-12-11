# Device Architecture — API 与新增测试契约草案

状态：待主代理冻结确认；本文件先于生产实现创建。现有 `acceptance-v1.md`、`protocol-v1.md`、fixtures、22 项核心测试及其预期不修改。本次新增层只在 App / Swift 软件侧实现，不烧录、不变更分区，不把 MockEInk 当作真实墨水屏。

## 调用边界

`Presentation → BlockExecutor → Capability → DeviceAdapter → Transport/backend`

- `StickS3Adapter` 固定一个 `DeviceDescriptor`，独占一个既有 `DeviceSession`。通过传入 `LabTransport` 创建 Session；Session、WireMessage、JSONValue 不暴露给界面。保留既有握手、队列、超时、重连、分片和 ACK 语义。
- `MockEInkAdapter` 使用独立 `MockEInkDevice` 虚拟后端；后端是这个模拟设备的内存传输/执行端，不经过 StickS3 握手，不虚构按键、IMU、BLE 或运行时硬件内存。
- Registry 通过稳定 UUID 寻址，不保存隐式“当前设备”；每次 Block 执行必须传 `targetID`。重复 UUID 明确报错。
- 同型号可有多个实例；一个 Transport 只能交给一个 Adapter/Session。旧 Session / Transport / Protocol / Models / MockTransport 文件保持原状。

## 共享能力与输入

以下类型位于 `LabCore`，公开可供 SwiftUI 使用。命名与签名是新增 XCTest 的编译契约；实现文件可按职责拆分。

```swift
public enum CapabilityID: String, Hashable, Sendable { case display, buttons, acceleration }
public enum DisplayColor: String, CaseIterable, Hashable, Sendable {
    case black, white, red, green, blue, yellow
}
public enum TextEncoding: String, Sendable { case ascii, utf8 }
public enum DisplayRefreshMode: String, Sendable { case immediate, explicitRefresh }

public struct DisplayCapability: Sendable {
    public let width: Int
    public let height: Int
    public let supportsClear: Bool
    public let textEncoding: TextEncoding
    public let supportedColors: Set<DisplayColor>
    public let maximumTextBytes: Int
    public let minimumRefreshInterval: TimeInterval
    public let refreshMode: DisplayRefreshMode
}
public struct ButtonCapability: Sendable { public let names: [String] }
public struct AccelerationCapability: Sendable {
    public let unit: String
    public let minimumHz: Int
    public let maximumHz: Int
    public let defaultHz: Int
}
public struct DeviceCapabilities: Sendable {
    public let display: DisplayCapability?
    public let buttons: ButtonCapability?
    public let acceleration: AccelerationCapability?
    public func supports(_ capability: CapabilityID) -> Bool
}
```

StickS3 的显示约束保持 v1：240×135、1…160 个 ASCII 字节（换行允许）、white/red/green/blue/yellow；IMU 依据本次真实握手能力开启，不能仅按型号猜测。这里的颜色/编码/范围由 Adapter 向 Capability 层提供，Block 不含设备型号判断。

MockEInk 的**软件测试配置**为 296×128、UTF-8、1…512 字节、black/white、显式刷新、相邻成功刷新之间至少 0.5 秒；不是任何真实墨水屏规格承诺。不支持 clearDisplay（`supportsClear=false`），无 buttons、acceleration。StickS3 的 `supportsClear=true`。合法文字先提交给后端，后端确认刷新完成后才改变可见文字并成功返回；编码、字节上限、颜色或刷新频率不合规时，明确失败且不提交后端。

## Block 元数据与执行

```swift
public enum BlockID: String, CaseIterable, Hashable, Sendable {
    case displayText, clearDisplay, buttonEvents, startAcceleration, stopAcceleration
}
public enum BlockKind: String, Sendable { case trigger, condition, action, data }
public enum BlockExecutionLocation: String, Hashable, Sendable { case app, device }
public struct BlockField: Sendable {
    public let name: String
    public let type: String
    public let description: String
    public let required: Bool
}
public struct BlockDefinition: Identifiable, Sendable {
    public let id: BlockID
    public let name: String
    public let description: String
    public let category: String
    public let kind: BlockKind
    public let input: [BlockField]
    public let output: [BlockField]
    public let requiredCapabilities: Set<CapabilityID>
    public let executionLocations: Set<BlockExecutionLocation>
    public let constraints: [String]
    public let resultDescription: String
    public let errorDescriptions: [String]
}
public enum BlockInput: Sendable {
    case none
    case displayText(text: String, color: DisplayColor)
    case sampleRate(Int)
}
public enum BlockOutput: Equatable, Sendable {
    case completed
    case observingButtons
    case sampling(hz: Int)
}
public struct BlockResult: Sendable {
    public let blockID: BlockID
    public let targetID: UUID
    public let output: BlockOutput
}
public enum BlockCatalog { public static let standard: [BlockDefinition] }

@MainActor public final class DeviceRegistry {
    public init()
    public var devices: [any DeviceAdapter] { get }
    public func register(_ adapter: any DeviceAdapter) throws
    public func adapter(for id: UUID) throws -> any DeviceAdapter
}
@MainActor public final class BlockExecutor {
    public init(registry: DeviceRegistry)
    public func execute(_ blockID: BlockID, targetID: UUID,
                        input: BlockInput = .none) async throws -> BlockResult
}
```

执行顺序：查目标 → 查就绪状态 → 查所需能力及操作支持（例如 `display.supportsClear`） → 查输入类型与设备约束 → 调用 Adapter → 等后端完成 → 返回结果。判断只使用能力描述，不按型号分支。BlockKind 固定为 Trigger / Condition / Action / Data；本阶段不实现 Condition 功能。`buttonEvents` 为 trigger，`startAcceleration` 的运动数据块为 data，其余三个为 action。`buttonEvents` 表示读取该设备已经订阅的按键事件源，执行成功输出 `observingButtons`；不凭空增加 `button.read` 固件指令。`startAcceleration` 输入采样率，输出设备确认的采样状态。停止、清屏输出 `completed`。其他能力不创建空实现。

## Adapter 与事件来源

```swift
public enum CapabilityOperation: Sendable {
    case displayText(text: String, color: DisplayColor)
    case clearDisplay
    case observeButtons
    case startAcceleration(hz: Int)
    case stopAcceleration
}
public struct DeviceEventSource: Equatable, Sendable {
    public let deviceID: UUID
    public let generation: UInt64
    public let isMock: Bool
}
public enum CapabilityEvent: Sendable {
    case buttonPressed(ButtonEvent)
    case acceleration(IMUSample)
    case displayRefreshed(text: String)
}
public struct SourcedDeviceEvent: Identifiable, Sendable {
    public let id: UUID
    public let source: DeviceEventSource
    public let receivedAt: Date
    public let event: CapabilityEvent
}
public struct SourcedDeviceLog: Identifiable, Sendable {
    public let id: UUID
    public let source: DeviceEventSource
    public let entry: LogEntry
}
public struct MotionSnapshot: Sendable {
    public let samples: [IMUSample]
    public let isStreaming: Bool
    public let targetHz: Int
    public let receivedCount: Int
    public let missingCount: Int
    public let duplicateOrOutOfOrderCount: Int
    public let elapsed: TimeInterval
    public let actualHz: Double
    public let interrupted: Bool
}
@MainActor public protocol DeviceAdapter: AnyObject {
    var descriptor: DeviceDescriptor { get }
    var state: ConnectionState { get }
    var generation: UInt64 { get }
    var capabilities: DeviceCapabilities { get }
    var events: [SourcedDeviceEvent] { get }
    var logs: [SourcedDeviceLog] { get }
    var motion: MotionSnapshot? { get }
    var buttonCount: Int { get }
    var lastError: String? { get }
    var lastPingMilliseconds: Double? { get }
    var canSimulateButtons: Bool { get }
    var diagnosticActions: [DeviceDiagnosticAction] { get }
    func connect() async throws
    func disconnect()
    func setForeground(_ foreground: Bool)
    func execute(_ operation: CapabilityOperation) async throws -> BlockOutput
    func simulateButton(_ name: String) throws
    func runDiagnostic(_ request: DeviceDiagnosticRequest) async throws -> DeviceDiagnosticResult
    func clearLogs()
    func exportLogs() -> String
}
```

Adapter 也校验公开 `execute` 的连接、能力、参数，避免绕过 Block 后越界。事件来源必须在接收时固定，不能在读取历史时套用当前 generation；不同设备可能具有相同 generation/sequence。历史上限沿用有界原则（事件/日志不超过 300，运动窗口不超过 120）。模拟/真实标签由每条来源携带。

诊断是已有真实功能的可选入口，不把 WireMessage 暴露到 UI：

```swift
public enum DeviceDiagnosticAction: String, CaseIterable, Sendable {
    case ping, memory, pixel, line, rectangle, brightness
}
public enum DeviceDiagnosticRequest: Sendable {
    case ping
    case memory
    case pixel(x: Int, y: Int, color: DisplayColor)
    case line(x: Int, y: Int, x2: Int, y2: Int, color: DisplayColor)
    case rectangle(x: Int, y: Int, width: Int, height: Int, color: DisplayColor, filled: Bool)
    case brightness(Int)
}
public struct DeviceDiagnosticResult: Sendable {
    public let text: String
    public let values: [String: Double]
}
```

StickS3 根据握手声明提供诊断；MockStick 不伪造 memory；MockEInk 不宣传未实现诊断。模拟按键只有具备该测试入口的 Adapter 返回 `canSimulateButtons=true`。界面通过这些通用接口读取状态，不获取 `DeviceSession`。

## 构造与可控模拟接口

```swift
@MainActor public final class StickS3Adapter: DeviceAdapter {
    public init(descriptor: DeviceDescriptor, transport: any LabTransport,
                automaticallyTick: Bool = true,
                now: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
                simulateButton: ((String) -> Void)? = nil)
}
@MainActor public final class MockEInkDevice {
    public init(automaticallyCompleteRefresh: Bool = true,
                now: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime })
    public var displayedText: String { get }
    public var displayedColor: DisplayColor { get }
    public var submittedUpdateCount: Int { get }
    public var pendingRefreshIDs: [UUID] { get }
    public var nextRefreshFailure: String?
    public func completeRefresh(id: UUID)
}
@MainActor public final class MockEInkAdapter: DeviceAdapter {
    public init(descriptor: DeviceDescriptor, backend: MockEInkDevice)
}
```

`automaticallyCompleteRefresh=false` 时测试显式完成 refresh，不能依赖真实 sleep。默认自动模式可异步完成，但也必须经过后端提交/确认。`nextRefreshFailure` 被下一次真实提交消费并抛出 `deviceFailure`。断开必须结束未完成调用；重连后旧 refresh token 的完成不会更新新连接或旧屏幕内容。计数记录后端已接收的有效更新，验证“非法输入未执行”。后台行为不扩大原 MVP 范围。

新增错误类型（`LocalizedError` 可用于中文 UI，关联文字由实现决定）：

```swift
public enum DeviceArchitectureError: Error, Equatable {
    case unknownDevice(UUID)
    case duplicateDevice(UUID)
    case notConnected(UUID)
    case unsupportedCapability(CapabilityID)
    case unsupportedOperation(String)
    case invalidParameter(String)
    case deviceFailure(String)
    case cancelled
    case busy
    case refreshThrottled
}
```

## 冻结测试范围

新增 `Tests/LabCoreTests/DeviceArchitectureTests.swift`，共 **12 项 XCTest**。旧 22 项不删除、不放宽、不替换；固定协议样本不变。新增文件允许在生产类型尚未实现时编译 RED，冻结之后再实现使其 GREEN。

1. 实际 Block 元数据完整。
2. 同一个 displayText Block 分别驱动 Stick 模拟设备和 MockEInk，检查后端可见内容。
3. ASCII 160 与 UTF-8 512/黑白限制不同；非法内容不执行。
4. MockEInk 无按键/IMU 且不支持 clearDisplay，分别明确 unsupportedCapability / unsupportedOperation("clearDisplay")，不发后端更新；直接调用 Adapter 也不能绕过能力检查。
5. 未连接和主动断开后不能执行。
6. 未知 UUID 和重复注册明确失败。
7. 同时注册两台同型号 Stick 模拟实例和第三台 MockEInk；相同 generation/sequence 的事件来源隔离；断开其中一台不影响另两台就绪、事件或显示执行。
8. 重连后旧事件来源保持原 generation，不重新标记。
9. EInk 刷新确认前 Block 不成功、不改变可见内容。
10. 断开重连后旧刷新完成不能污染新调用。
11. 真实虚拟后端失败传播到 Block。
12. 显式刷新最小间隔被执行，提前请求不送后端。
