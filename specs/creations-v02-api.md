# Pocket Lab v0.2 — When / Do 作品 API 与测试契约

状态：测试与本契约在新作品生产实现前冻结，指纹见 `CREATIONS-V02-FROZEN.sha256`。现有 35 项核心测试、冻结协议样本、旧五个通信源文件、固件和 CoreBluetoothTransport 不改。本阶段仅手机软件；Hello 与按键计数器是定义数据，不能按作品 ID、名称或模板类型在运行器里分支实现。

## 最小边界与必要扩展

`Presentation → CreationRunner → BlockExecutor → Capability → Adapter → Transport/backend`。

新增一个 `Creations.swift`；最小扩展 `Blocks.swift` 的本地动作/上下文参数；`DeviceArchitecture.swift` 与两个 Adapter 仅新增显式更新订阅。旧 `DeviceSession`、旧 `MockTransport`、协议及真实 BLE 保持不变。

选择显式订阅，不把 Observation 环形历史当消息队列：Observation 允许合并更新，而历史最多 300 项，连续事件可能在观察者恢复前被截断。每 Adapter 最多 8 个订阅，MainActor 同步交付，注册不重放历史；UI 仍观察已有数组。订阅只在 Adapter 内发布，不覆盖或改动 `transport.onEvent`。

```swift
public enum DeviceAdapterUpdate {
    case event(SourcedDeviceEvent)
    case connectionChanged(state: ConnectionState, generation: UInt64)
}
// 加到 DeviceAdapter；所有调用与回调均在 MainActor。
func subscribeUpdates(_ observer: @escaping @MainActor (DeviceAdapterUpdate) -> Void) throws -> UUID
func unsubscribeUpdates(_ token: UUID)
```

订阅已满抛 `DeviceArchitectureError.busy`。发布之前先更新 source/history/seen 索引，再通知，避免 handler 解绑/断开时重入 capture 重复发布。每次交付用 handler 快照遍历。不得在 getter 重新贴来源。状态与代号变化也要可靠通知：不能仅观察 `@ObservationIgnored` 的 generation。

## 作品定义：一目标、一个 When、有序 Do

```swift
public enum CreationWhen: Equatable, Sendable {
    case buttonPressed(name: String)
    case manual
}
public enum TextBinding: Equatable, Sendable {
    case literal(String)
    case number(prefix: String)
}
public enum CreationActionInput: Sendable {
    case none
    case text(TextBinding, color: DisplayColor)
}
public struct CreationAction: Sendable {
    public let blockID: BlockID
    public let input: CreationActionInput
    public init(blockID: BlockID, input: CreationActionInput = .none)
}
public struct CreationDefinition: Identifiable, Sendable {
    public let id: String
    public let name: String
    public let targetID: UUID
    public let when: CreationWhen
    public let actions: [CreationAction]
    public init(id: String, name: String, targetID: UUID,
                when: CreationWhen, actions: [CreationAction])
}
public enum CreationTemplates {
    public static func hello(targetID: UUID,
        when: CreationWhen = .buttonPressed(name: "A"),
        color: DisplayColor = .white) -> CreationDefinition
    public static func counter(targetID: UUID,
        when: CreationWhen = .buttonPressed(name: "A"),
        color: DisplayColor = .white) -> CreationDefinition
}
```

- Hello 的 Do 是 `.displayText` + `.literal("Hello")`。
- 计数器的 Do 顺序为 `.incrementCounter`，然后 `.displayText` + `.number(prefix: "")`。两步共享本次 run 的手机上下文。默认显示 `1` / `2`，兼容 ASCII。
- 自定义同样的数据（不同 ID/name、多次 increment、不同 prefix）必须沿相同执行路径工作。
- `number(prefix:)` 只读取唯一计数值并拼接前缀，不引入表达式、脚本、字符串求值、变量语言或跨设备动作。
- 按键名称取目标 `ButtonCapability.names`，不以型号猜测。manual 是手机触发，不制造 `button.pressed`，因此仅有显示能力的 EInk 能复用相同 Do。
- Do 为 1…8 个真实 Action 积木。本阶段绑定输入只覆盖 text 与 none；不把 Trigger/Condition/Data 当作 Action 执行。定义验证需明确拒绝未知/不兼容操作。

## 通用手机动作与 Block 上下文

```swift
@Observable @MainActor public final class CreationContext {
    public init(counter: Int = 0)
    public private(set) var counter: Int
}
// BlockID 新增 .incrementCounter。
// BlockOutput 新增 .counter(Int)。
// BlockCatalog 新增 localActions: [BlockDefinition]，不改变 standard。

@MainActor public final class BlockExecutor {
    public func execute(_ blockID: BlockID, targetID: UUID,
        input: BlockInput = .none,
        context: CreationContext? = nil) async throws -> BlockResult
}
```

`incrementCounter` 属于 `BlockKind.action`、`executionLocations=[.app]`、`requiredCapabilities=[]`；说明、input/output、constraints、result/error 元数据完整。现有 `BlockCatalog.standard` 五个定义保持不变，其非空硬件能力要求不套在手机动作上。

本地动作仍校验 target UUID 已注册，但无需设备 Ready 或任何硬件能力；必须提供 context，缺失或非 `.none` 输入抛 `DeviceArchitectureError.invalidParameter`。先查取消再修改，整数溢出明确失败且原值保持。硬件积木的连接/能力/参数/确认行为不变。

CreationRunner 自己在开始及每一步前检查绑定连接：因此运行中的本地动作不会在失联后继续跑。运行器将 TextBinding 解析为普通 `BlockInput.displayText`，所有 Do（包括 increment）都交同一个 BlockExecutor，不能直接修改计数或直接调用 Session/Adapter 绕开积木。

## 运行器与可观察状态

```swift
public enum CreationState: String, Sendable { case idle, running, stopped, failed }
public enum CreationStopReason: String, Sendable {
    case user, connectionChanged, background, targetChanged, replaced
}
public enum CreationFailureReason: String, Sendable { case actionFailed, queueOverflow }
public enum CreationError: Error, Equatable {
    case invalidDefinition(String)
    case unsupportedTrigger(String)
    case notRunning
    case notForeground
    case manualTriggerUnavailable
    case queueOverflow
    case cancelled
}
@Observable @MainActor public final class CreationRunner {
    public init(registry: DeviceRegistry, executor: BlockExecutor? = nil)
    public private(set) var state: CreationState
    public private(set) var stopReason: CreationStopReason?
    public private(set) var failureReason: CreationFailureReason?
    public private(set) var definition: CreationDefinition?
    public private(set) var runID: UUID?
    public private(set) var boundGeneration: UInt64?
    public private(set) var context: CreationContext
    public private(set) var startedExecutionCount: Int
    public private(set) var completedExecutionCount: Int
    public private(set) var lastCompletedActionCount: Int
    public private(set) var lastActionCount: Int
    public private(set) var lastConfirmedText: String?
    public private(set) var lastError: String?
    public private(set) var isExecuting: Bool
    public var pendingTriggerCount: Int { get } // 在途 + 排队，最多 8
    public static let maximumPendingTriggers: Int // 8
    public func start(_ definition: CreationDefinition) async throws
    public func manualTrigger() throws
    public func stop(reason: CreationStopReason = .user)
    public func setForeground(_ foreground: Bool)
    public func targetDidChange(to targetID: UUID?)
}
```

初始 idle/context=0。running 同时涵盖等待触发与执行动作，`isExecuting` 区分执行中。`startedExecutionCount` 在一个触发出队开始执行时 +1；仅整条动作列表成功才增加 `completedExecutionCount`。`lastCompletedActionCount/lastActionCount` 展示当前/最近触发已确认完成的步骤。`lastConfirmedText` 只来自成功显示积木的设备确认；本次 run 初始 nil。

开始策略：先检查调用任务取消与前台状态（后台显式 start 抛 `CreationError.notForeground`），再验证目标、Ready、When 能力、Action 类型与可静态确定的参数；不合法定义抛错，不运行。有效新 start 取代旧 run，取消并等待旧 worker 清理，然后重新核对设备、绑定固定 UUID + 当前 generation，创建全新 context=0 与 runID 并订阅。从这一刻开始接收新事件。旧取消/完成不能改新 run 状态、上下文、计数或确认文字。start 自身取消不能让作品稍后偷偷启动；等待旧 worker 清理期间发生 stop、换目标、后台或更新的 start，必须使该等待中的启动意图失效，清理结束后抛取消，不得覆盖较新的意图或状态。

每个按键触发只接受已绑定设备、同 generation、匹配按键名。用设备序号的 UInt32 环形高水位排除重复/乱序（不能只用重新生成的事件 UUID），开始时以该连接现有按钮历史建立基线，不重放历史。来源不符事件不能污染这个基线。manual 只接受手动 When，硬件按键不能替代 manual。

每个 runner 同时只有一个活动作品。AppModel 持有唯一 runner；切换 Tab 不停止。用户停止、换目标、进入后台、连接/代号变化时：立即停收、解绑订阅、清队列并取消 worker，保留已发生的部分结果供查看。回来/重连不自动运行。换成相同 target UUID 不应停止；真正换目标或 nil 才停止。

并发触发采用有界串行 FIFO，**在途 + 排队总数最多 8**。callback 只检查来源/入队，不 await 动作。第 9 次触发让 run 显式 failed(queueOverflow)，清队列并取消在途；manualTrigger 同时抛 queueOverflow。每步 await 前后核对 runID、目标 UUID、generation、Ready、Task 取消。

动作失败不重试，终止 run 并解绑/清队列，failureReason=actionFailed。已完成动作不回滚，例如 counter=1、increment 完成而 display 失败时，展示 `1/2` 步、started=1、completed=0、counter=1；后续按键或重连不能再加一次。重新 start 清零后用户可明确再试。

## 新增测试（先 RED 后生产）

独立文件 `packages/LabCore/Tests/LabCoreTests/CreationTests.swift`，14 项；原 35 项与协议 fixtures 保持原文件。

1. 模板是定义数据，本地 increment 元数据/上下文/无硬件执行/缺 context/溢出。
2. Hello：旧事件不重放、B 过滤、A 实际通过协议显示 Hello、停止后不执行。
3. Counter：实际后端依次显示 1/2，独立于原 Session 按键累计，重新 start 重新计数。
4. 自定义 ID/name + 两个 increment + 绑定前缀，验证有序通用动作而非模板硬编码。
5. EInk manual 复用显示动作及 counter；不能假装拥有硬件按钮。
6. 未知目标、非 Ready、不支持的按钮/动作和非法文字均在开始时拒绝；空 Do、超过 8 个 Do、非 Action 积木明确拒绝，无后端执行。
7. 计数已增后显示失败，准确保留部分完成，失败后无重试或重复加数。
8. 停止取消在途刷新；旧 token/Task 不能污染新 run；新 context 独立；已取消 start 与等待旧 worker 清理时 stop/换目标/取消该 start 均不能偷偷启动。
9. 断开重连停止且不重放，只有显式新 start 才重新绑定新 generation。
10. 8 个触发有界串行，每次确认后才开始下一条，实际显示顺序 1…8。
11. 第 9 个触发显式 queueOverflow 并取消在途，不能假成功或静默丢弃。
12. 后台/真正换目标停止；后台显式 start 被拒绝，回前台/同目标不会自动运行或误停。
13. 其他设备、旧代号、重复序号/乱序过滤，不污染正确触发。
14. 显式订阅无历史重放、350 次同步按键完整序列逐项匹配不重不漏（UI 历史仍有界），最多 8 订阅、解绑有效。

使用原字节驱动 MockTransport、独立 MockEInkDevice、可控时钟/刷新完成事件；不依赖长 sleep、不写测试期望来迎合实现、不操作真实硬件。
