import Foundation
import Observation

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
public enum BlockInput: Sendable { case none, displayText(text: String, color: DisplayColor), sampleRate(Int) }
public enum BlockOutput: Equatable, Sendable { case completed, observingButtons, sampling(hz: Int) }
public struct BlockResult: Sendable {
    public let blockID: BlockID
    public let targetID: UUID
    public let output: BlockOutput
}
public enum BlockCatalog {
    public static let standard: [BlockDefinition] = [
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
    public func execute(_ blockID: BlockID, targetID: UUID, input: BlockInput = .none) async throws -> BlockResult {
        let adapter = try registry.adapter(for: targetID)
        guard adapter.state == .ready else { throw DeviceArchitectureError.notConnected(targetID) }
        try CapabilityValidation.checkCancellation()
        let operation: CapabilityOperation
        switch (blockID, input) {
        case (.displayText, .displayText(let text, let color)): operation = .displayText(text: text, color: color)
        case (.clearDisplay, .none): operation = .clearDisplay
        case (.buttonEvents, .none): operation = .observeButtons
        case (.startAcceleration, .sampleRate(let hz)): operation = .startAcceleration(hz: hz)
        case (.stopAcceleration, .none): operation = .stopAcceleration
        default: throw DeviceArchitectureError.invalidParameter("输入类型与积木不匹配")
        }
        try CapabilityValidation.validate(operation, adapter: adapter)
        let generation = adapter.generation
        let output = try await adapter.execute(operation)
        try CapabilityValidation.checkCancellation()
        guard adapter.generation == generation, adapter.state == .ready else { throw DeviceArchitectureError.notConnected(targetID) }
        return BlockResult(blockID: blockID, targetID: targetID, output: output)
    }
}
