import Foundation

/// A stable producer address, independent of the order or the name of a step.
public enum NumberSource: Codable, Hashable, Sendable {
    case counter, step(UUID)
}

public enum NumericComparison: String, Codable, CaseIterable, Sendable {
    case less, atMost, equal, notEqual, atLeast, greater

    public func matches(_ a: Int, _ b: Int) -> Bool {
        switch self {
        case .less: return a < b
        case .atMost: return a <= b
        case .equal: return a == b
        case .notEqual: return a != b
        case .atLeast: return a >= b
        case .greater: return a > b
        }
    }
}

extension BlockCatalog {
    static let logic: [BlockDefinition] = [
        logicBlock(.randomNumber, "生成随机数", "在包含两端的范围内抽取一个整数。", ["起点", "终点"], "两端在 -9999 到 9999 之间，起点不超过终点"),
        logicBlock(.compare, "如果满足，否则", "比较两个数，只执行选中的一项。", ["左侧数值", "比较方式", "右侧数值"], "只允许一层判断"),
        logicBlock(.waitForButton, "等待按键", "等待新按键并返回手机测得的毫秒数。", ["按键", "超时秒数"], "1 到 30 秒，目标需支持对应按键")
    ]

    private static func logicBlock(_ id: BlockID, _ name: String, _ description: String,
                                   _ inputs: [String], _ constraint: String) -> BlockDefinition {
        let comparison = id == .compare
        let types = id == .waitForButton ? ["String","Double"] : comparison ? ["Int","NumericComparison","Int"] : ["Int","Int"]
        return BlockDefinition(id: id, name: name, description: description, category: "手机逻辑",
            kind: comparison ? .condition : .action,
            input: zip(inputs, types).map { BlockField(name: $0, type: $1, description: $0, required: true) },
            output: [BlockField(name: comparison ? "matched" : "number", type: comparison ? "Bool" : "Int",
                                description: description, required: true)],
            requiredCapabilities: id == .waitForButton ? [.buttons] : [], executionLocations: [.app],
            constraints: [constraint], resultDescription: description,
            errorDescriptions: ["参数不符合约束", "操作取消", "设备断开"] + (id == .waitForButton ? ["按键等待超时"] : []))
    }
}

/// Consumes only events delivered by the runner's source-checked subscription.
/// Each timeout/cancellation belongs to exactly one wait.
@MainActor final class ButtonGate {
    private var waiter: CheckedContinuation<Int, Error>?
    private var deadline: Task<Void, Never>?
    private var token = UUID()
    private var start: TimeInterval = 0
    private var limit: Double = 0
    private(set) var button: String?

    func wait(_ name: String, timeout: Double) async throws -> Int {
        try Task.checkCancellation()
        guard waiter == nil else { throw DeviceArchitectureError.busy }
        let id = UUID()
        token = id
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                start = ProcessInfo.processInfo.systemUptime
                limit = timeout
                button = name
                waiter = continuation
                deadline = Task { @MainActor [weak self] in
                    do { try await Task.sleep(for: .seconds(timeout)) } catch { return }
                    if self?.token == id { self?.timeout() }
                }
            }
        } onCancel: {
            Task { @MainActor [weak self] in
                if self?.token == id { self?.cancel() }
            }
        }
    }
    func press(_ name: String) {
        guard name == button else { return }
        let seconds = ProcessInfo.processInfo.systemUptime - start
        if seconds >= limit { timeout() }
        else { finish(.success(Int((seconds * 1000).rounded()))) }
    }
    func cancel() { finish(.failure(CreationError.cancelled)) }
    private func timeout() { finish(.failure(LabError.timeout("等待按键"))) }
    private func finish(_ result: Result<Int, Error>) {
        deadline?.cancel()
        deadline = nil
        button = nil
        let continuation = waiter
        waiter = nil
        continuation?.resume(with: result)
    }
}

extension CreationTemplates {
    public static func dice(targetID: UUID) -> CreationDefinition {
        let roll = UUID()
        return CreationDefinition(id: "dice", name: "电子骰子", targetID: targetID, when: .shake(threshold: 0.35),
            actions: [.init(blockID: .randomNumber, input: .random(1, 6), stepID: roll),
                      message(.value(.step(roll), prefix: "", suffix: ""))])
    }

    public static func exercise(targetID: UUID) -> CreationDefinition {
        let count = UUID()
        return CreationDefinition(id: "exercise", name: "运动挑战", targetID: targetID, when: .shake(threshold: 0.35),
            actions: [.init(blockID: .incrementCounter, stepID: count),
                      .init(blockID: .compare, input: .branch(.step(count), .atLeast, 5,
                          then: message(.literal("DONE")),
                          otherwise: message(.value(.step(count), prefix: "", suffix: "/5"))), stepID: UUID())])
    }

    public static func reaction(targetID: UUID) -> CreationDefinition {
        let delay = UUID(), result = UUID()
        return CreationDefinition(id: "reaction", name: "反应力挑战", targetID: targetID, when: .manual,
            actions: [message(.literal("READY")),
                      .init(blockID: .randomNumber, input: .random(1, 3), stepID: delay),
                      .init(blockID: .wait, input: .delay(.step(delay)), stepID: UUID()),
                      message(.literal("GO")),
                      .init(blockID: .waitForButton, input: .button("A", timeout: 10), stepID: result),
                      .init(blockID: .compare, input: .branch(.step(result), .less, 500,
                          then: message(.value(.step(result), prefix: "FAST ", suffix: "ms")),
                          otherwise: message(.value(.step(result), prefix: "", suffix: "ms"))), stepID: UUID())])
    }
    private static func message(_ source: TextBinding) -> CreationAction {
        .init(blockID: .displayText, input: .text(source, color: .white), stepID: UUID())
    }
}

extension CreationAction {
    public var cost: Int {
        if case .branch = input { return 3 }
        return 1
    }

    /// Prove every possible integer used for a delay is in bounds before actuating hardware.
    var outputRange: ClosedRange<Int>? {
        switch (blockID, input) {
        case (.randomNumber, .random(let low, let high)) where low <= high: return low...high
        case (.batteryLevel, .none): return 0...100
        case (.incrementCounter, .none): return 1...Int.max
        case (.waitForButton, .button(_, let seconds)) where (1...30).contains(seconds): return 0...Int(ceil(seconds * 1000))
        default: return nil
        }
    }
}
