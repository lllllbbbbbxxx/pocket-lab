import Foundation
import Observation

public enum BlockID: String, CaseIterable, Hashable, Codable, Sendable {
    case randomNumber, compare, waitForButton, batteryLevel
    case stopwatch, elapsedTime
    case drawPixel, drawLine, drawRectangle, setBrightness
    case displayText, clearDisplay, buttonEvents, startAcceleration, stopAcceleration, incrementCounter, wait, counterAtLeast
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
public enum StopwatchOperation: String, CaseIterable, Codable, Sendable { case start, pause, reset, toggle }
public enum BlockInput: Sendable {
    case random(Int, Int), compare(Int, NumericComparison, Int), button(String, timeout: Double)
    case none, stopwatch(StopwatchOperation), display(DisplayAction), displayText(text: String, color: DisplayColor), sampleRate(Int), wait(seconds: Double), minimumCounter(Int) }
public enum BlockOutput: Equatable, Sendable { case number(Int), elapsedTime(TimeInterval), completed, observingButtons, sampling(hz: Int), counter(Int), condition(Bool) }
public struct BlockResult: Sendable {
    public let blockID: BlockID
    public let targetID: UUID
    public let output: BlockOutput
}
public enum BlockCatalog {
    public static let localData: [BlockDefinition] = [
        BlockDefinition(id: .elapsedTime, name: "秒表时间", description: "读取本次作品秒表的累计秒数。", category: "手机数据", kind: .data,
            input: [], output: [BlockField(name: "seconds", type: "Double", description: "秒表读数（秒）", required: true)],
            requiredCapabilities: [], executionLocations: [.app], constraints: ["仅读取当前作品，未开始时为零"],
            resultDescription: "返回已计时的秒数", errorDescriptions: ["目标未注册", "缺少上下文", "输入不匹配", "操作已取消"])
    ]
    public static let localActions: [BlockDefinition] = logic + [
        BlockDefinition(id: .stopwatch, name: "秒表", description: "开始或继续、暂停、重置或切换计时。", category: "手机控制", kind: .action,
            input: [BlockField(name: "operation", type: "StopwatchOperation", description: "秒表操作", required: true)],
            output: [], requiredCapabilities: [], executionLocations: [.app], constraints: ["作品停止时暂停，切换时从零开始新一轮"],
            resultDescription: "更新本次作品的秒表", errorDescriptions: ["目标未注册", "缺少上下文", "输入不匹配", "操作已取消"]),
        BlockDefinition(id: .incrementCounter, name: "计数加一", description: "将本次作品的手机计数值加一。", category: "手机计算", kind: .action,
            input: [], output: [BlockField(name: "counter", type: "Int", description: "增加后的本次作品计数", required: true)],
            requiredCapabilities: [], executionLocations: [.app], constraints: ["必须提供本次作品上下文；整数不能溢出"],
            resultDescription: "返回增加后的计数，不发送硬件指令", errorDescriptions: ["目标未注册", "缺少上下文", "输入不匹配", "整数溢出", "操作已取消"]),
        BlockDefinition(id: .wait, name: "等待", description: "在手机上等待指定时间后继续。", category: "手机控制", kind: .action,
            input: [BlockField(name: "seconds", type: "Double", description: "等待秒数", required: true)], output: [],
            requiredCapabilities: [], executionLocations: [.app], constraints: ["0.1…10秒；停止时取消等待"],
            resultDescription: "等待完成", errorDescriptions: ["秒数无效", "操作已取消"]),
        BlockDefinition(id: .counterAtLeast, name: "计数至少", description: "计数不足时跳过本轮剩余动作。", category: "手机判断", kind: .condition,
            input: [BlockField(name: "minimum", type: "Int", description: "最低计数", required: true)],
            output: [BlockField(name: "matched", type: "Bool", description: "条件是否满足", required: true)],
            requiredCapabilities: [], executionLocations: [.app], constraints: ["阈值1…100；条件不满足不计完整完成"],
            resultDescription: "返回条件结果", errorDescriptions: ["缺少上下文", "阈值无效", "操作已取消"])
    ]
    public static let standard: [BlockDefinition] = DisplayTool.allCases.map(\.definition) + [
        BlockDefinition(id: .batteryLevel, name: "读取电量", description: "读取目标设备的剩余电量，可用于显示和判断。", category: "设备", kind: .action,
            input: [], output: [BlockField(name: "percent", type: "Int", description: "剩余电量百分比", required: true)],
            requiredCapabilities: [.battery], executionLocations: [.device], constraints: ["0 到 100 的整数，部分设备按电压估算"],
            resultDescription: "返回本次设备读数", errorDescriptions: ["设备未连接", "不支持电量", "读数不可用"]),
        BlockDefinition(id: .displayText, name: "显示文字", description: "将文字交给指定设备，等待设备完成显示。", category: "显示", kind: .action,
            input: [BlockField(name: "text", type: "String", description: "需要显示的文字", required: true),
                    BlockField(name: "color", type: "DisplayColor", description: "设备支持的文字颜色", required: true)],
            output: [BlockField(name: "confirmed", type: "Bool", description: "设备已确认完成", required: true)],
            requiredCapabilities: [.display], executionLocations: [.app],
            constraints: ["使用目标设备声明的编码、字节上限、颜色与刷新间隔"], resultDescription: "收到后端完成确认后成功",
            errorDescriptions: ["设备未连接", "文字或颜色不支持", "刷新过快", "设备执行失败或连接中断"]),
        BlockDefinition(id: .clearDisplay, name: "清屏", description: "仅对声明支持清屏的设备执行清屏。", category: "显示", kind: .action,
            input: [], output: [BlockField(name: "confirmed", type: "Bool", description: "设备已确认清屏", required: true)],
            requiredCapabilities: [.display], executionLocations: [.app], constraints: ["display.supportsClear 必须为 true"],
            resultDescription: "设备清屏确认", errorDescriptions: ["设备未连接", "不支持清屏", "设备执行失败"]),
        BlockDefinition(id: .buttonEvents, name: "按键事件", description: "观察指定设备的实体按键事件及来源。", category: "输入", kind: .trigger,
            input: [], output: [BlockField(name: "button", type: "ButtonEvent", description: "按键、序号、设备时间与接收时间", required: true)],
            requiredCapabilities: [.buttons], executionLocations: [.app], constraints: ["设备必须声明按键能力；不发送虚构的读取指令"],
            resultDescription: "可观察已订阅的按键事件", errorDescriptions: ["设备未连接", "无按键能力"]),
        BlockDefinition(id: .startAcceleration, name: "运动数据", description: "开始接收指定设备的三轴加速度数据。", category: "传感器", kind: .data,
            input: [BlockField(name: "hz", type: "Int", description: "目标采样频率", required: true)],
            output: [BlockField(name: "sample", type: "IMUSample", description: "设备实际发送的加速度样本", required: true)],
            requiredCapabilities: [.acceleration], executionLocations: [.app], constraints: ["频率须在设备声明范围内；实际实收频率单独显示"],
            resultDescription: "设备确认采集后持续提供带来源的样本", errorDescriptions: ["设备未连接", "无加速度能力", "采样率越界", "设备执行失败"]),
        BlockDefinition(id: .stopAcceleration, name: "停止运动采集", description: "停止指定设备当前的加速度采集。", category: "传感器", kind: .action,
            input: [], output: [BlockField(name: "confirmed", type: "Bool", description: "设备已确认停止", required: true)],
            requiredCapabilities: [.acceleration], executionLocations: [.app], constraints: ["停止后不接收旧实验流，保留本次累计统计"],
            resultDescription: "设备停止确认", errorDescriptions: ["设备未连接", "无加速度能力", "设备执行失败"])
    ]
}

@Observable @MainActor public final class DeviceRegistry {
    public private(set) var devices: [any DeviceAdapter] = []
    public init() {}
    public func register(_ adapter: any DeviceAdapter) throws {
        guard !devices.contains(where: { $0.descriptor.id == adapter.descriptor.id }) else {
            throw DeviceArchitectureError.duplicateDevice(adapter.descriptor.id)
        }
        devices.append(adapter)
    }
    public func adapter(for id: UUID) throws -> any DeviceAdapter {
        guard let adapter = devices.first(where: { $0.descriptor.id == id }) else { throw DeviceArchitectureError.unknownDevice(id) }
        return adapter
    }
}
@MainActor public final class BlockExecutor {
    private let registry: DeviceRegistry
    public init(registry: DeviceRegistry) { self.registry = registry }
    public func execute(_ blockID: BlockID, targetID: UUID, input: BlockInput = .none,
                        context: CreationContext? = nil) async throws -> BlockResult {
        try validate(blockID, targetID: targetID, input: input, context: context)
        switch input {
        case .random(let low, let high):
            return BlockResult(blockID: blockID, targetID: targetID, output: .number(Int.random(in: low...high)))
        case .compare(let left, let op, let right):
            return BlockResult(blockID: blockID, targetID: targetID, output: .condition(op.matches(left, right)))
        case .button(let name, let timeout):
            guard let context else { throw CreationError.notRunning }
            let elapsed = try await context.buttonGate.wait(name, timeout: timeout)
            try CapabilityValidation.checkCancellation()
            return BlockResult(blockID: blockID, targetID: targetID, output: .number(elapsed))
        default: break
        }
        if blockID == .stopwatch, let context, case .stopwatch(let operation) = input {
            context.controlStopwatch(operation)
            return BlockResult(blockID: blockID, targetID: targetID, output: .completed)
        }
        if blockID == .elapsedTime, let context {
            return BlockResult(blockID: blockID, targetID: targetID, output: .elapsedTime(context.elapsedTime))
        }
        if blockID == .incrementCounter, let context {
            return BlockResult(blockID: blockID, targetID: targetID, output: .counter(try context.increment()))
        }
        if blockID == .counterAtLeast, let context, case .minimumCounter(let minimum) = input {
            return BlockResult(blockID: blockID, targetID: targetID, output: .condition(context.counter >= minimum))
        }
        if blockID == .wait, case .wait(let seconds) = input {
            try await Task.sleep(for: .seconds(seconds))
            try CapabilityValidation.checkCancellation()
            return BlockResult(blockID: blockID, targetID: targetID, output: .completed)
        }
        let adapter = try registry.adapter(for: targetID)
        let operation = try operation(for: blockID, input: input)
        let generation = adapter.generation
        let output = try await adapter.execute(operation)
        try CapabilityValidation.checkCancellation()
        guard adapter.generation == generation, adapter.state == .ready else { throw DeviceArchitectureError.notConnected(targetID) }
        return BlockResult(blockID: blockID, targetID: targetID, output: output)
    }
    /// Creation validation uses the same rules without executing or mutating context.
    func validate(_ blockID: BlockID, targetID: UUID, input: BlockInput, context: CreationContext?) throws {
        try CapabilityValidation.checkCancellation()
        let adapter = try registry.adapter(for: targetID)
        switch blockID {
        case .randomNumber:
            guard case .random(let low, let high) = input,
                  low >= -9999, low <= high, high <= 9999 else {
                throw DeviceArchitectureError.invalidParameter("随机整数需在 -9999 到 9999 之间，起点不能大于终点")
            }
            return
        case .compare:
            guard case .compare = input else { throw DeviceArchitectureError.invalidParameter("请选择两个数字进行比较") }
            return
        case .waitForButton:
            guard case .button(let name, let seconds) = input, (1...30).contains(seconds), context != nil else {
                throw DeviceArchitectureError.invalidParameter("等待按键需要作品，超时需为 1 到 30 秒")
            }
            guard adapter.capabilities.buttons?.names.contains(name) == true else { throw CreationError.unsupportedTrigger(name) }
            return
        default: break
        }
        if blockID == .stopwatch || blockID == .elapsedTime {
            guard context != nil else { throw DeviceArchitectureError.invalidParameter("秒表需要作品上下文") }
            switch (blockID, input) {
            case (.stopwatch, .stopwatch), (.elapsedTime, .none): return
            default: throw DeviceArchitectureError.invalidParameter("秒表输入不匹配")
            }
        }
        if blockID == .incrementCounter {
            guard case .none = input, context != nil else { throw DeviceArchitectureError.invalidParameter("计数动作需要上下文且无输入参数") }
            return
        }
        if blockID == .counterAtLeast {
            guard case .minimumCounter(let minimum) = input, context != nil, (1...100).contains(minimum) else {
                throw DeviceArchitectureError.invalidParameter("计数条件需要上下文和1…100的阈值")
            }
            return
        }
        if blockID == .wait {
            guard case .wait(let seconds) = input, seconds.isFinite, (0.1...10).contains(seconds) else {
                throw DeviceArchitectureError.invalidParameter("等待时间需为0.1…10秒")
            }
            return
        }
        try CapabilityValidation.validate(operation(for: blockID, input: input), adapter: adapter)
    }
    private func operation(for blockID: BlockID, input: BlockInput) throws -> CapabilityOperation {
        switch (blockID, input) {
        case (.displayText, .displayText(let text, let color)): return .displayText(text: text, color: color)
        case (let id, .display(let action)) where id == action.tool.blockID: return .display(action)
        case (.batteryLevel, .none): return .readBattery
        case (.clearDisplay, .none): return .clearDisplay
        case (.buttonEvents, .none): return .observeButtons
        case (.startAcceleration, .sampleRate(let hz)): return .startAcceleration(hz: hz)
        case (.stopAcceleration, .none): return .stopAcceleration
        default: throw DeviceArchitectureError.invalidParameter("输入类型与积木不匹配")
        }
    }
}
