import Foundation
import Observation

public enum CreationWhen: Equatable, Codable, Sendable { case buttonPressed(name: String), manual, shake(threshold: Double) }
public enum TextBinding: Equatable, Codable, Sendable { case literal(String), number(prefix: String), elapsedTime }
public enum CreationActionInput: Codable, Sendable { case none, stopwatch(StopwatchOperation), display(DisplayAction), text(TextBinding, color: DisplayColor), wait(seconds: Double), minimumCounter(Int) }
public struct CreationAction: Codable, Sendable {
    public let blockID: BlockID
    public let input: CreationActionInput
    public init(blockID: BlockID, input: CreationActionInput = .none) { self.blockID = blockID; self.input = input }
}
public struct CreationDefinition: Identifiable, Sendable {
    public let id: String
    public let name: String
    public let targetID: UUID
    public let when: CreationWhen
    public static let defaultShakeCooldown: TimeInterval = 0.6
    public let shakeCooldown: TimeInterval
    public let actions: [CreationAction]
    public init(id: String, name: String, targetID: UUID, when: CreationWhen, actions: [CreationAction],
                shakeCooldown: TimeInterval = Self.defaultShakeCooldown) {
        self.shakeCooldown = shakeCooldown
        self.id = id; self.name = name; self.targetID = targetID; self.when = when; self.actions = actions
    }
}
public enum CreationTemplates {
    public static func shakeStopwatch(targetID: UUID, color: DisplayColor = .white) -> CreationDefinition {
        CreationDefinition(id: "shake-stopwatch", name: "摇晃计时", targetID: targetID, when: .shake(threshold: 0.35),
            actions: [.init(blockID: .stopwatch, input: .stopwatch(.toggle)),
                      .init(blockID: .displayText, input: .text(.elapsedTime, color: color))])
    }
    public static func hello(targetID: UUID, when: CreationWhen = .buttonPressed(name: "A"),
                             color: DisplayColor = .white) -> CreationDefinition {
        CreationDefinition(id: "hello", name: "Hello", targetID: targetID, when: when,
            actions: [CreationAction(blockID: .displayText, input: .text(.literal("Hello"), color: color))])
    }
    public static func counter(targetID: UUID, when: CreationWhen = .buttonPressed(name: "A"),
                               color: DisplayColor = .white) -> CreationDefinition {
        CreationDefinition(id: "counter", name: "按键计数器", targetID: targetID, when: when,
            actions: [CreationAction(blockID: .incrementCounter),
                      CreationAction(blockID: .displayText, input: .text(.number(prefix: ""), color: color))])
    }
}

@Observable @MainActor public final class CreationContext {
    public private(set) var counter: Int
    private let now: () -> TimeInterval
    private var accumulated: TimeInterval = 0
    private var startedAt: TimeInterval?
    // For a leading stopwatch step, exclude time spent waiting for a previous display acknowledgment.
    @ObservationIgnored fileprivate var triggerTime: TimeInterval?
    public var isTiming: Bool { startedAt != nil }
    public var elapsedTime: TimeInterval { elapsed(at: now()) }
    public var stopwatchText: String { String(format: "%.2fs", elapsedTime) }

    public init(counter: Int = 0, now: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }) {
        self.counter = counter
        self.now = now
    }

    private func elapsed(at instant: TimeInterval) -> TimeInterval {
        accumulated + (startedAt.map { max(0, instant - $0) } ?? 0)
    }

    func controlStopwatch(_ operation: StopwatchOperation) {
        let instant = triggerTime ?? now()
        switch operation {
        case .start:
            if !isTiming { startedAt = instant }
        case .pause:
            accumulated = elapsed(at: instant)
            startedAt = nil
        case .reset:
            accumulated = 0
            startedAt = nil
        case .toggle:
            if isTiming {
                accumulated = elapsed(at: instant)
                startedAt = nil
            } else {
                accumulated = 0
                startedAt = instant
            }
        }
    }

    // Only the local BlockExecutor action mutates context. A creation merely binds
    // the result into a later action, so templates need no special execution code.
    func increment() throws -> Int {
        try CapabilityValidation.checkCancellation()
        let (next, overflow) = counter.addingReportingOverflow(1)
        guard !overflow else { throw DeviceArchitectureError.invalidParameter("计数已达到整数上限") }
        counter = next; return next
    }
}
public enum CreationState: String, Sendable { case idle, running, stopped, failed }
public enum CreationStopReason: String, Sendable { case user, connectionChanged, background, targetChanged, replaced }
public enum CreationFailureReason: String, Sendable { case actionFailed, queueOverflow }
public enum CreationError: Error, Equatable, LocalizedError {
    case invalidDefinition(String), unsupportedTrigger(String), notRunning, notForeground
    case manualTriggerUnavailable, queueOverflow, cancelled
    public var errorDescription: String? {
        switch self {
        case .invalidDefinition(let message): return "作品定义无效：\(message)"
        case .unsupportedTrigger(let button): return "目标设备没有按键 \(button)"
        case .notRunning: return "作品尚未运行或已经停止"
        case .notForeground: return "App 在后台，不能开始作品"
        case .manualTriggerUnavailable: return "此作品未选择手机手动触发"
        case .queueOverflow: return "待处理触发已超过 8 次，作品已停止"
        case .cancelled: return "作品启动或执行已取消"
        }
    }
}

/// One foreground creation, one target, one connection generation and a bounded FIFO of trigger times.
@Observable @MainActor public final class CreationRunner {
    public static let maximumPendingTriggers = 8
    public private(set) var state: CreationState = .idle
    public private(set) var stopReason: CreationStopReason?
    public private(set) var failureReason: CreationFailureReason?
    public private(set) var definition: CreationDefinition?
    public private(set) var runID: UUID?
    public private(set) var boundGeneration: UInt64?
    public private(set) var context = CreationContext()
    public private(set) var startedExecutionCount = 0
    public private(set) var completedExecutionCount = 0
    public private(set) var skippedExecutionCount = 0
    public private(set) var lastCompletedActionCount = 0
    public private(set) var lastActionCount = 0
    public private(set) var lastConfirmedDisplayAction: String?
    public private(set) var lastConfirmedText: String?
    public private(set) var lastError: String?
    public private(set) var isExecuting = false
    public private(set) var ownsMotionStream = false
    public private(set) var motionStartPending = false
    public var pendingTriggerCount: Int { queuedTriggers.count + (isExecuting ? 1 : 0) }
    private var queuedTriggers: [TimeInterval] = []
    @ObservationIgnored private let now: () -> TimeInterval
    @ObservationIgnored private var lastShake: TimeInterval?
    @ObservationIgnored private var liveColor: DisplayColor?
    @ObservationIgnored private var refreshTimer: Task<Void, Never>?
    @ObservationIgnored private let registry: DeviceRegistry
    @ObservationIgnored private let executor: BlockExecutor
    @ObservationIgnored private var foreground = true
    @ObservationIgnored private var startIntent: UInt64 = 0
    @ObservationIgnored private var pendingTargetID: UUID?
    @ObservationIgnored private var subscription: (adapter: any DeviceAdapter, token: UUID)?
    @ObservationIgnored private var worker: Task<Void, Never>?
    @ObservationIgnored private var workerID: UUID?
    @ObservationIgnored private var buttonHighWater: UInt32?
    @ObservationIgnored private var motionHighWater: UInt32?
    @ObservationIgnored private var shakeArmed = true
    @ObservationIgnored private var motionStop: Task<Void, Never>?

    public init(registry: DeviceRegistry, executor: BlockExecutor? = nil,
                now: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }) {
        self.now = now
        self.registry = registry; self.executor = executor ?? BlockExecutor(registry: registry)
    }

    public func start(_ candidate: CreationDefinition) async throws {
        try checkStartCancellation()
        guard !motionStartPending else { throw DeviceArchitectureError.busy }
        guard foreground else { throw CreationError.notForeground }
        let adapter = try validate(candidate)
        let initialGeneration = adapter.generation
        // Keep the old Task handle until cleanup completes. Starting new work on
        // the same backend before cancellation returns could leave it busy or
        // allow an old continuation to overwrite the new run.
        stop(reason: .replaced)
        let intent = startIntent
        pendingTargetID = candidate.targetID
        defer { if startIntent == intent { pendingTargetID = nil } }
        let previousWorker = worker
        await previousWorker?.value
        await motionStop?.value
        try checkStartCancellation()
        guard startIntent == intent else { throw CreationError.cancelled }
        guard foreground else { throw CreationError.notForeground }
        guard adapter.generation == initialGeneration else { throw CreationError.cancelled }
        _ = try validate(candidate)

        if case .shake = candidate.when {
            guard adapter.motion?.isStreaming != true else { throw DeviceArchitectureError.busy }
            motionStartPending = true
            defer { motionStartPending = false }
            _ = try await executor.execute(.startAcceleration, targetID: candidate.targetID, input: .sampleRate(10))
            guard startIntent == intent, foreground, adapter.generation == initialGeneration, !Task.isCancelled else {
                // This start owned the stream, but was cancelled before a run was published.
                if adapter.state == .ready, adapter.generation == initialGeneration {
                    _ = try? await executor.execute(.stopAcceleration, targetID: candidate.targetID)
                }
                throw CreationError.cancelled
            }
            ownsMotionStream = true
        }

        let token = UUID()
        let observer: UUID
        do { observer = try adapter.subscribeUpdates { [weak self] update in self?.receive(update, run: token) } }
        catch {
            if ownsMotionStream {
                ownsMotionStream = false
                _ = try? await executor.execute(.stopAcceleration, targetID: candidate.targetID)
            }
            throw error
        }
        definition = candidate; runID = token; boundGeneration = initialGeneration
        context = CreationContext(now: now); startedExecutionCount = 0; completedExecutionCount = 0
        skippedExecutionCount = 0
        lastCompletedActionCount = 0; lastActionCount = candidate.actions.count
        lastConfirmedDisplayAction = nil
        lastConfirmedText = nil; lastError = nil; failureReason = nil; stopReason = nil
        queuedTriggers.removeAll(); isExecuting = false
        buttonHighWater = nil
        motionHighWater = nil; shakeArmed = true; lastShake = nil
        // Establish a sequence baseline without replaying existing UI history.
        for event in adapter.events where event.source.deviceID == candidate.targetID && event.source.generation == initialGeneration {
            if case .buttonPressed(let button) = event.event { _ = advanceSequence(button.sequence) }
        }
        subscription = (adapter, observer)
        state = .running
    }

    public func manualTrigger() throws {
        guard state == .running, let definition else { throw CreationError.notRunning }
        guard definition.when == .manual else { throw CreationError.manualTriggerUnavailable }
        guard bindingIsCurrent() else { stop(reason: .connectionChanged); throw CreationError.notRunning }
        try enqueue()
    }
    public func stop(reason: CreationStopReason = .user) {
        startIntent &+= 1; pendingTargetID = nil
        stopWork()
        state = .stopped; stopReason = reason
    }
    public func setForeground(_ foreground: Bool) {
        self.foreground = foreground
        if !foreground { stop(reason: .background) }
    }
    public func targetDidChange(to targetID: UUID?) {
        guard let currentTarget = pendingTargetID ?? definition?.targetID else { return }
        if currentTarget != targetID { stop(reason: .targetChanged) }
    }

    private func validate(_ candidate: CreationDefinition) throws -> any DeviceAdapter {
        let adapter = try registry.adapter(for: candidate.targetID)
        guard adapter.state == .ready else { throw DeviceArchitectureError.notConnected(candidate.targetID) }
        if case .buttonPressed(let name) = candidate.when {
            guard let buttons = adapter.capabilities.buttons else { throw DeviceArchitectureError.unsupportedCapability(.buttons) }
            guard buttons.names.contains(name) else { throw CreationError.unsupportedTrigger(name) }
        }
        if case .shake(let threshold) = candidate.when {
            guard (0...2).contains(candidate.shakeCooldown) else {
                throw CreationError.invalidDefinition("摇晃防抖间隔需为 0…2 秒")
            }
            guard threshold.isFinite, (0.2...2).contains(threshold) else {
                throw CreationError.invalidDefinition("摇晃阈值需为0.2…2g")
            }
            guard let motion = adapter.capabilities.acceleration, motion.unit == "g" else {
                throw DeviceArchitectureError.unsupportedCapability(.acceleration)
            }
            guard (motion.minimumHz...motion.maximumHz).contains(10) else {
                throw CreationError.invalidDefinition("摇晃触发需要目标支持10 Hz加速度采集")
            }
            guard adapter.motion?.isStreaming != true ||
                  (ownsMotionStream && definition?.targetID == candidate.targetID && boundGeneration == adapter.generation) else {
                throw DeviceArchitectureError.busy
            }
        }
        guard (1...8).contains(candidate.actions.count) else { throw CreationError.invalidDefinition("Do 需要 1…8 个动作") }
        let validationContext = CreationContext()
        for action in candidate.actions {
            guard let block = (BlockCatalog.standard + BlockCatalog.localActions).first(where: { $0.id == action.blockID }),
                  block.kind == .action || block.kind == .condition else { throw CreationError.invalidDefinition("Do 只能包含 Action / Condition 积木") }
            try executor.validate(action.blockID, targetID: candidate.targetID,
                                  input: resolved(action.input, context: validationContext), context: validationContext)
        }
        return adapter
    }
    private func resolved(_ input: CreationActionInput, context: CreationContext) -> BlockInput {
        switch input {
        case .display(let action): return .display(action)
        case .none: return .none
        case .stopwatch(let operation): return .stopwatch(operation)
        case .text(.elapsedTime, let color): return .displayText(text: context.stopwatchText, color: color)
        case .text(.literal(let text), let color): return .displayText(text: text, color: color)
        case .text(.number(let prefix), let color): return .displayText(text: prefix + String(context.counter), color: color)
        case .wait(let seconds): return .wait(seconds: seconds)
        case .minimumCounter(let value): return .minimumCounter(value)
        }
    }
    private func receive(_ update: DeviceAdapterUpdate, run: UUID) {
        guard state == .running, runID == run, let definition else { return }
        guard bindingIsCurrent() else { stop(reason: .connectionChanged); return }
        switch update {
        case .connectionChanged(let state, let generation):
            if state != .ready || generation != boundGeneration { stop(reason: .connectionChanged) }
        case .event(let value):
            guard value.source.deviceID == definition.targetID, value.source.generation == boundGeneration else { return }
            switch (definition.when, value.event) {
            case (.buttonPressed(let wanted), .buttonPressed(let button)):
                guard advanceSequence(button.sequence), button.button == wanted else { return }
                do { try enqueue() } catch { /* overflow is already visible */ }
            case (.shake(let threshold), .acceleration(let sample)):
                guard advanceMotionSequence(sample.sequence), sample.unit == "g" else { return }
                let magnitude = (sample.ax * sample.ax + sample.ay * sample.ay + sample.az * sample.az).squareRoot()
                guard magnitude.isFinite else { return }
                let deviation = abs(magnitude - 1)
                if deviation < threshold * 0.5 { shakeArmed = true }
                else if shakeArmed && deviation >= threshold {
                    shakeArmed = false
                    let instant = now()
                    if let lastShake, instant - lastShake < definition.shakeCooldown { return }
                    lastShake = instant
                    do { try enqueue(at: instant) } catch { /* overflow is already visible */ }
                }
            default: return
            }
        }
    }
    private func advanceSequence(_ sequence: UInt32) -> Bool {
        if let previous = buttonHighWater {
            let delta = sequence &- previous
            guard delta > 0 && delta < 0x80000000 else { return false }
        }
        buttonHighWater = sequence; return true
    }
    private func advanceMotionSequence(_ sequence: UInt32) -> Bool {
        if let previous = motionHighWater {
            let delta = sequence &- previous
            guard delta > 0 && delta < 0x80000000 else { return false }
        }
        motionHighWater = sequence; return true
    }
    private func bindingIsCurrent() -> Bool {
        guard foreground, let definition, let generation = boundGeneration,
              let adapter = try? registry.adapter(for: definition.targetID) else { return false }
        return adapter.state == .ready && adapter.generation == generation
    }
    private func enqueue(at instant: TimeInterval? = nil) throws {
        guard pendingTriggerCount < Self.maximumPendingTriggers else {
            fail(CreationError.queueOverflow, reason: .queueOverflow)
            throw CreationError.queueOverflow
        }
        queuedTriggers.append(instant ?? now())
        refreshTimer?.cancel()
        startWorker()
    }

    // Refresh ticks never become user triggers. Use the same worker for all
    // display writes, and schedule the next tick only after confirmation.
    private func scheduleRefresh(run: UUID) {
        guard state == .running, runID == run, context.isTiming, liveColor != nil,
              let definition, let display = try? registry.adapter(for: definition.targetID).capabilities.display,
              display.refreshMode == .immediate else { return }
        let delay = max(0.2, display.minimumRefreshInterval)
        refreshTimer = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .seconds(delay)) } catch { return }
            guard let self, !Task.isCancelled, self.runID == run, self.state == .running else { return }
            self.startWorker(refresh: true)
        }
    }

    private func startWorker(refresh: Bool = false) {
        guard worker == nil, let run = runID else { return }
        let id = UUID(); workerID = id
        worker = Task { @MainActor [weak self] in await self?.drain(run: run, workerID: id, refresh: refresh) }
    }
    private func drain(run: UUID, workerID id: UUID, refresh: Bool) async {
        defer {
            if workerID == id {
                worker = nil; workerID = nil; isExecuting = false
                scheduleRefresh(run: run)
            }
        }
        if refresh, queuedTriggers.isEmpty, let color = liveColor, let definition {
            do {
                try verifyRun(run)
                let text = context.stopwatchText
                if lastConfirmedText != text {
                    _ = try await executor.execute(.displayText, targetID: definition.targetID,
                                                   input: .displayText(text: text, color: color))
                    try verifyRun(run)
                    lastConfirmedText = text
                    lastConfirmedDisplayAction = text
                }
            } catch {
                if state == .running, runID == run {
                    if bindingIsCurrent() { fail(error, reason: .actionFailed) }
                    else { stop(reason: .connectionChanged) }
                }
                return
            }
        }
        while state == .running, runID == run, !queuedTriggers.isEmpty, let definition {
            guard bindingIsCurrent() else { stop(reason: .connectionChanged); return }
            let triggerTime = queuedTriggers.removeFirst()
            isExecuting = true
            startedExecutionCount += 1; lastCompletedActionCount = 0; lastActionCount = definition.actions.count
            let runContext = context
            var skippedThisRound = false
            do {
                for action in definition.actions {
                    try verifyRun(run)
                    let input = resolved(action.input, context: runContext)
                    if lastCompletedActionCount == 0, action.blockID == .stopwatch {
                        runContext.triggerTime = triggerTime
                    }
                    defer { runContext.triggerTime = nil }
                    let result = try await executor.execute(action.blockID, targetID: definition.targetID, input: input, context: runContext)
                    try verifyRun(run)
                    lastCompletedActionCount += 1
                    if result.output == .condition(false) {
                        skippedExecutionCount += 1
                        skippedThisRound = true
                        break
                    }
                    switch action.input {
                    case .text(.elapsedTime, let color): liveColor = color
                    case .text: liveColor = nil
                    case .display(let drawing) where drawing.tool != .brightness: liveColor = nil
                    case .none where action.blockID == .clearDisplay: liveColor = nil
                    default: break
                    }
                    switch input {
                    case .displayText(let text, _):
                        lastConfirmedText = text
                        lastConfirmedDisplayAction = text
                    case .display(let drawing): lastConfirmedDisplayAction = drawing.tool.title
                    case .none where action.blockID == .clearDisplay:
                        lastConfirmedText = ""
                        lastConfirmedDisplayAction = "清屏"
                    default: break
                    }
                }
                if !skippedThisRound { completedExecutionCount += 1 }
                isExecuting = false
            } catch {
                guard state == .running, runID == run else { return }
                if !bindingIsCurrent() { stop(reason: .connectionChanged) }
                else { fail(error, reason: .actionFailed) }
                return
            }
        }
    }
    private func verifyRun(_ run: UUID) throws {
        guard !Task.isCancelled, state == .running, runID == run else { throw CreationError.cancelled }
        guard bindingIsCurrent() else { throw DeviceArchitectureError.notConnected(definition!.targetID) }
    }
    private func checkStartCancellation() throws {
        if Task.isCancelled { throw CreationError.cancelled }
    }
    private func stopWork() {
        refreshTimer?.cancel()
        refreshTimer = nil
        liveColor = nil
        context.triggerTime = nil
        context.controlStopwatch(.pause)
        if ownsMotionStream, let definition, let generation = boundGeneration,
           let adapter = try? registry.adapter(for: definition.targetID), adapter.state == .ready,
           adapter.generation == generation, adapter.motion?.isStreaming == true {
            let targetID = definition.targetID
            motionStop = Task { @MainActor [executor] in
                _ = try? await executor.execute(.stopAcceleration, targetID: targetID)
            }
        }
        ownsMotionStream = false
        if let subscription { subscription.adapter.unsubscribeUpdates(subscription.token) }
        subscription = nil; queuedTriggers.removeAll(); isExecuting = false
        worker?.cancel()
    }
    private func fail(_ error: Error, reason: CreationFailureReason) {
        startIntent &+= 1; pendingTargetID = nil
        stopWork(); state = .failed; failureReason = reason; stopReason = nil; lastError = error.localizedDescription
    }
}
