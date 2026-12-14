import Foundation
import Observation

/// Independent in-memory display backend. It is not StickS3, BLE, or a claim
/// about a real e-ink panel. Only completed refreshes change visible contents.
@Observable @MainActor public final class MockEInkDevice {
    public private(set) var displayedText = ""
    public private(set) var displayedColor: DisplayColor = .black
    public private(set) var submittedUpdateCount = 0
    public private(set) var pendingRefreshIDs: [UUID] = []
    public var nextRefreshFailure: String?
    public static let displayCapability = DisplayCapability(width: 296, height: 128, supportsClear: false,
        textEncoding: .utf8, supportedColors: [.black, .white], maximumTextBytes: 512,
        minimumRefreshInterval: 0.5, refreshMode: .explicitRefresh)
    @ObservationIgnored private let automaticallyCompleteRefresh: Bool
    @ObservationIgnored private let now: () -> TimeInterval
    @ObservationIgnored private var connected = false
    @ObservationIgnored private var connectionGeneration: UInt64 = 0
    @ObservationIgnored private var lastSuccessfulRefresh: TimeInterval?
    @ObservationIgnored private var pending: PendingRefresh?
    private struct PendingRefresh {
        let id: UUID
        let generation: UInt64
        let text: String
        let color: DisplayColor
        let continuation: CheckedContinuation<Void, Error>
    }
    public init(automaticallyCompleteRefresh: Bool = true,
                now: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }) {
        self.automaticallyCompleteRefresh = automaticallyCompleteRefresh; self.now = now
    }
    fileprivate func open() -> UInt64 {
        if connected { return connectionGeneration }
        connectionGeneration &+= 1; connected = true
        return connectionGeneration
    }
    fileprivate func close() -> UInt64 {
        connected = false; connectionGeneration &+= 1
        finishRefresh(.failure(DeviceArchitectureError.cancelled))
        return connectionGeneration
    }
    fileprivate func update(text: String, color: DisplayColor, generation: UInt64) async throws {
        guard connected, generation == connectionGeneration else { throw DeviceArchitectureError.cancelled }
        guard pending == nil else { throw DeviceArchitectureError.busy }
        try CapabilityValidation.checkCancellation()
        if let lastSuccessfulRefresh, now() - lastSuccessfulRefresh < Self.displayCapability.minimumRefreshInterval {
            throw DeviceArchitectureError.refreshThrottled
        }
        let token = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                guard !Task.isCancelled else { continuation.resume(throwing: DeviceArchitectureError.cancelled); return }
                pending = PendingRefresh(id: token, generation: generation, text: text, color: color, continuation: continuation)
                pendingRefreshIDs = [token]; submittedUpdateCount += 1
                if let failure = nextRefreshFailure {
                    nextRefreshFailure = nil
                    finishRefresh(.failure(DeviceArchitectureError.deviceFailure(failure)))
                } else if automaticallyCompleteRefresh {
                    Task { @MainActor [weak self] in
                        await Task.yield()
                        self?.completeRefresh(id: token)
                    }
                }
            }
        } onCancel: { [weak self] in
            Task { @MainActor in self?.cancelRefresh(id: token) }
        }
    }
    public func completeRefresh(id: UUID) {
        guard let pending, pending.id == id, connected, pending.generation == connectionGeneration else { return }
        displayedText = pending.text; displayedColor = pending.color
        lastSuccessfulRefresh = now()
        finishRefresh(.success(()))
    }
    private func cancelRefresh(id: UUID) {
        guard pending?.id == id else { return }
        finishRefresh(.failure(DeviceArchitectureError.cancelled))
    }
    private func finishRefresh(_ result: Result<Void, Error>) {
        // Clear ownership before resuming: cancellation, disconnect and completion
        // can race, but a continuation is never resumed twice or overwritten.
        let continuation = pending?.continuation
        pending = nil; pendingRefreshIDs = []
        continuation?.resume(with: result)
    }
}

@Observable @MainActor public final class MockEInkAdapter: DeviceAdapter {
    public let descriptor: DeviceDescriptor
    public private(set) var state: ConnectionState = .idle
    public private(set) var generation: UInt64 = 0
    public private(set) var events: [SourcedDeviceEvent] = []
    public private(set) var logs: [SourcedDeviceLog] = []
    public private(set) var lastError: String?
    @ObservationIgnored private let backend: MockEInkDevice
    @ObservationIgnored private let updates = AdapterUpdateObservers()
    public init(descriptor: DeviceDescriptor, backend: MockEInkDevice) {
        // This constructor represents a virtual device even if a caller supplies
        // an incorrectly labeled descriptor; it must never masquerade as hardware.
        self.descriptor = DeviceDescriptor(id: descriptor.id, name: descriptor.name, isMock: true)
        self.backend = backend
    }
    public var capabilities: DeviceCapabilities { DeviceCapabilities(display: MockEInkDevice.displayCapability) }
    public var motion: MotionSnapshot? { nil }
    public var buttonCount: Int { 0 }
    public var lastPingMilliseconds: Double? { nil }
    public var canSimulateButtons: Bool { false }
    public var diagnosticActions: [DeviceDiagnosticAction] { [] }
    public func connect() async throws {
        try CapabilityValidation.checkCancellation()
        if state == .ready { return }
        let startingGeneration = generation
        state = .connecting
        publishConnection()
        // A synchronous subscriber may disconnect inside this notification.
        // Its newer intent wins; never reopen the backend after that callback.
        guard state == .connecting, generation == startingGeneration else { throw DeviceArchitectureError.cancelled }
        try CapabilityValidation.checkCancellation()
        generation = backend.open()
        let connectedGeneration = generation
        lastError = nil; state = .ready
        record("STATE", message: "Mock E-Ink 已就绪（独立软件后端）", epoch: generation)
        publishConnection()
        guard state == .ready, generation == connectedGeneration else { throw DeviceArchitectureError.cancelled }
    }
    public func disconnect() {
        let oldGeneration = generation
        generation = backend.close()
        state = .idle
        record("STATE", message: "已断开，未完成刷新已取消", epoch: oldGeneration)
        publishConnection()
    }
    public func setForeground(_ foreground: Bool) {
        if !foreground { disconnect() }
    }
    public func execute(_ operation: CapabilityOperation) async throws -> BlockOutput {
        let epoch = generation
        do {
            try CapabilityValidation.checkCancellation()
            try CapabilityValidation.validate(operation, adapter: self)
            lastError = nil
            switch operation {
            case .displayText(let text, let color):
                record("TX", message: "请求刷新 \(text.utf8.count) bytes，颜色 \(color.rawValue)", epoch: epoch)
                try await backend.update(text: text, color: color, generation: epoch)
                try CapabilityValidation.checkCancellation()
                guard state == .ready, generation == epoch else { throw DeviceArchitectureError.notConnected(descriptor.id) }
                // Read confirmed backend contents, not the caller's optimistic input.
                appendEvent(.displayRefreshed(text: backend.displayedText), epoch: epoch)
                record("RX", message: "虚拟后端已确认刷新：\(backend.displayedText)", epoch: epoch)
                return .completed
            case .display(let action): throw DeviceArchitectureError.unsupportedOperation(action.tool.title)
            case .clearDisplay: throw DeviceArchitectureError.unsupportedOperation("clearDisplay")
            case .readBattery: throw DeviceArchitectureError.unsupportedCapability(.battery)
            case .observeButtons: throw DeviceArchitectureError.unsupportedCapability(.buttons)
            case .startAcceleration, .stopAcceleration: throw DeviceArchitectureError.unsupportedCapability(.acceleration)
            }
        } catch {
            let failure = (error as? DeviceArchitectureError) ?? (error is CancellationError ? .cancelled : .deviceFailure(error.localizedDescription))
            if generation == epoch { lastError = failure.localizedDescription }
            record("ERROR", message: failure.localizedDescription, epoch: epoch)
            throw failure
        }
    }
    public func simulateButton(_ name: String) throws { throw DeviceArchitectureError.unsupportedCapability(.buttons) }
    public func runDiagnostic(_ request: DeviceDiagnosticRequest) async throws -> DeviceDiagnosticResult {
        throw DeviceArchitectureError.unsupportedOperation(request.action.rawValue)
    }
    public func clearLogs() { logs.removeAll() }
    public func subscribeUpdates(_ observer: @escaping @MainActor (DeviceAdapterUpdate) -> Void) throws -> UUID {
        try updates.subscribe(observer)
    }
    public func unsubscribeUpdates(_ token: UUID) { updates.unsubscribe(token) }
    public func exportLogs() -> String {
        "Pocket Lab | MOCK E-INK / 软件模拟（非真实硬件）\ndevice_id=\(descriptor.id.uuidString) state=\(state.label)\n" + logs.map {
            "[\($0.source.deviceID.uuidString) generation=\($0.source.generation) MOCK] \($0.entry.line)"
        }.joined(separator: "\n")
    }
    private func origin(_ epoch: UInt64) -> DeviceEventSource {
        DeviceEventSource(deviceID: descriptor.id, generation: epoch, isMock: true)
    }
    private func appendEvent(_ event: CapabilityEvent, epoch: UInt64) {
        let value = SourcedDeviceEvent(source: origin(epoch), event: event)
        events.append(value)
        if events.count > 300 { events.removeFirst(events.count - 300) }
        updates.publish(.event(value))
    }
    private func publishConnection() { updates.publish(.connectionChanged(state: state, generation: generation)) }
    private func record(_ direction: String, message: String, epoch: UInt64) {
        let entry = LogEntry(id: UUID(), timestamp: Date(), direction: direction, messageID: nil, type: "mock.eink", message: message)
        logs.append(SourcedDeviceLog(source: origin(epoch), entry: entry))
        if logs.count > 300 { logs.removeFirst(logs.count - 300) }
    }
}
