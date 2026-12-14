import Foundation
import Observation

/// One fixed device owns one unchanged v1 Session. Protocol bytes never enter UI.
@Observable @MainActor public final class StickS3Adapter: DeviceAdapter {
    public let descriptor: DeviceDescriptor
    public private(set) var events: [SourcedDeviceEvent] = []
    public private(set) var logs: [SourcedDeviceLog] = []
    private var batterySample: (generation: UInt64, percent: Int)?
    @ObservationIgnored private var batteryMonitor: Task<Void, Never>?
    public var batteryPercent: Int? {
        guard state == .ready, let batterySample, batterySample.generation == generation else { return nil }
        return batterySample.percent
    }
    private var operationError: String?
    @ObservationIgnored private let session: DeviceSession
    @ObservationIgnored private let tappedTransport: SourceCapturingTransport
    @ObservationIgnored private let simulate: ((String) -> Void)?
    @ObservationIgnored private var sourceGeneration: UInt64 = 0
    @ObservationIgnored private var seenLogs: Set<UUID> = []
    @ObservationIgnored private var seenButtons: Set<UUID> = []
    @ObservationIgnored private var seenSamples: Set<UUID> = []
    @ObservationIgnored private var connectionWaiter: (token: UUID, continuation: CheckedContinuation<Void, Error>)?
    @ObservationIgnored private var connectionAttempt: UUID?
    @ObservationIgnored private let updates = AdapterUpdateObservers()
    @ObservationIgnored private var publishedState: ConnectionState = .idle
    @ObservationIgnored private var publishedGeneration: UInt64 = 0

    public init(descriptor: DeviceDescriptor, transport: any LabTransport, automaticallyTick: Bool = true,
                now: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
                simulateButton: ((String) -> Void)? = nil) {
        self.descriptor = descriptor; simulate = simulateButton
        let tap = SourceCapturingTransport(inner: transport)
        tappedTransport = tap
        session = DeviceSession(transport: tap, automaticallyTick: automaticallyTick, now: now)
        tap.beforeDisconnect = { [weak self] in
            self?.captureSessionHistory()
            self?.operationError = nil
        }
        tap.beforeConnect = { [weak self] generation in
            guard let self else { return }
            self.operationError = nil
            self.sourceGeneration = generation
            self.captureSessionHistory()
        }
        tap.didDeliver = { [weak self] event in
            guard let self else { return }
            if let epoch = event.connectionGeneration, epoch != self.sourceGeneration { return }
            // The event's original epoch survives Session.clearLink incrementing its counter.
            self.captureSessionHistory()
            self.resolveConnectionWaiter()
        }
        observeSession()
    }
    public var state: ConnectionState { session.state }
    public var generation: UInt64 { session.connectionGeneration }
    public var buttonCount: Int { session.buttonCount }
    public var lastError: String? { operationError ?? session.lastError }
    public var lastPingMilliseconds: Double? { session.lastRoundTripMilliseconds }
    public var canSimulateButtons: Bool { descriptor.isMock && simulate != nil && capabilities.buttons != nil }
    public var capabilities: DeviceCapabilities {
        guard let info = session.info else { return DeviceCapabilities() }
        let display: DisplayCapability? = info.supports("display.text") ? DisplayCapability(
            width: 240, height: 135, supportsClear: info.supports("display.clear"), textEncoding: .ascii,
            supportedColors: [.white, .red, .green, .blue, .yellow], maximumTextBytes: 160,
            minimumRefreshInterval: 0, refreshMode: .immediate,
            tools: Set(DisplayTool.allCases.filter { info.supports($0.command) })) : nil
        let buttons = info.supports("button.pressed") ? ButtonCapability(names: ["A", "B"]) : nil
        let motion = ["imu.start", "imu.stop", "imu.sample"].allSatisfy(info.supports)
            ? AccelerationCapability(unit: "g", minimumHz: 1, maximumHz: 20, defaultHz: 10) : nil
        return DeviceCapabilities(display: display, buttons: buttons, acceleration: motion, battery: info.supports("device.battery"))
    }
    public var motion: MotionSnapshot? {
        // Preserve interrupted experiment statistics after a disconnect; an adapter
        // with no confirmed IMU support has neither samples nor a prior stream.
        guard capabilities.acceleration != nil || session.totalSampleCount > 0 || session.experimentInterrupted else { return nil }
        return MotionSnapshot(samples: session.samples, isStreaming: session.isStreaming, targetHz: session.targetSampleRate,
            receivedCount: session.totalSampleCount, missingCount: session.missingSampleCount,
            duplicateOrOutOfOrderCount: session.duplicateOrOutOfOrderSampleCount, elapsed: session.samplingElapsed,
            actualHz: session.totalReceivedSampleRate, interrupted: session.experimentInterrupted)
    }
    public var diagnosticActions: [DeviceDiagnosticAction] {
        guard let info = session.info else { return [] }
        let mapping: [(DeviceDiagnosticAction, String)] = [(.ping, "ping"), (.memory, "device.memory"),
            (.pixel, "display.pixel"), (.line, "display.line"), (.rectangle, "display.rect"), (.brightness, "display.brightness")]
        return mapping.compactMap { info.supports($0.1) ? $0.0 : nil }
    }

    public func connect() async throws {
        try CapabilityValidation.checkCancellation()
        if state == .ready { return }
        guard connectionWaiter == nil else { throw DeviceArchitectureError.busy }
        captureSessionHistory(); operationError = nil
        let token = UUID()
        connectionAttempt = token
        defer { if connectionAttempt == token { connectionAttempt = nil } }
        do {
            try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { continuation in
                    connectionWaiter = (token, continuation)
                    session.connect(to: descriptor)
                    captureSessionHistory()
                    resolveConnectionWaiter()
                }
            } onCancel: { [weak self] in
                Task { @MainActor in self?.cancelConnection(token: token) }
            }
            if Task.isCancelled { cancelConnection(token: token); throw DeviceArchitectureError.cancelled }
        } catch { throw normalized(error) }
    }
    public func disconnect() {
        captureSessionHistory()
        finishConnection(.failure(DeviceArchitectureError.cancelled))
        connectionAttempt = nil
        session.disconnect()
        captureSessionHistory()
    }
    public func setForeground(_ foreground: Bool) {
        captureSessionHistory()
        if !foreground { finishConnection(.failure(DeviceArchitectureError.cancelled)); connectionAttempt = nil }
        session.setForeground(foreground)
        captureSessionHistory()
    }
    public func execute(_ operation: CapabilityOperation) async throws -> BlockOutput {
        let epoch = generation
        do {
            try CapabilityValidation.checkCancellation()
            try CapabilityValidation.validate(operation, adapter: self)
            operationError = nil
            let output: BlockOutput
            switch operation {
            case .displayText(let text, let color):
                try await session.sendText(text, color: color.rawValue)
                try verifyCompletion(epoch)
                appendEvent(.displayRefreshed(text: text), epoch: epoch)
                output = .completed
            case .clearDisplay:
                try await session.clearDisplay()
                try verifyCompletion(epoch)
                appendEvent(.displayRefreshed(text: ""), epoch: epoch)
                output = .completed
            case .display(let drawing):
                _ = try await runDiagnostic(drawing.diagnosticRequest)
                output = .completed
            case .readBattery: output = .number(try await readBattery(epoch: epoch))
            case .observeButtons: output = .observingButtons
            case .startAcceleration(let hz):
                try await session.startIMU(hz: hz)
                output = .sampling(hz: session.targetSampleRate)
            case .stopAcceleration:
                try await session.stopIMU()
                output = .completed
            }
            try verifyCompletion(epoch)
            captureSessionHistory()
            return output
        } catch {
            captureSessionHistory()
            let failure = normalized(error)
            if generation == epoch { operationError = failure.localizedDescription }
            throw failure
        }
    }
    public func simulateButton(_ name: String) throws {
        guard state == .ready else { throw DeviceArchitectureError.notConnected(descriptor.id) }
        guard let buttons = capabilities.buttons else { throw DeviceArchitectureError.unsupportedCapability(.buttons) }
        guard canSimulateButtons, let simulate else { throw DeviceArchitectureError.unsupportedOperation("simulateButton") }
        guard buttons.names.contains(name) else { throw DeviceArchitectureError.invalidParameter("未知按键 \(name)") }
        simulate(name)
    }
    public func runDiagnostic(_ request: DeviceDiagnosticRequest) async throws -> DeviceDiagnosticResult {
        let epoch = generation
        do {
            guard state == .ready else { throw DeviceArchitectureError.notConnected(descriptor.id) }
            guard diagnosticActions.contains(request.action) else { throw DeviceArchitectureError.unsupportedOperation(request.action.rawValue) }
            try CapabilityValidation.checkCancellation()
            operationError = nil
            let result: DeviceDiagnosticResult
            switch request {
            case .ping:
                let ms = try await session.ping()
                result = DeviceDiagnosticResult(text: String(format: "往返 %.2f ms", ms), values: ["rtt_ms": ms])
            case .memory:
                let response = try await session.request("device.memory")
                let values = response.payload.compactMapValues(\.number)
                result = DeviceDiagnosticResult(text: values.keys.sorted().map { "\($0)=\(values[$0]!)" }.joined(separator: "\n"), values: values)
            case .pixel(let x, let y, let color):
                try validatePoint(x, y, color: color)
                _ = try await session.request("display.pixel", payload: ["x": .number(Double(x)), "y": .number(Double(y)), "color": .string(color.rawValue)])
                result = DeviceDiagnosticResult(text: "设备已确认绘制像素")
            case .line(let x, let y, let x2, let y2, let color):
                try validatePoint(x, y, color: color); try validatePoint(x2, y2, color: color)
                _ = try await session.request("display.line", payload: ["x": .number(Double(x)), "y": .number(Double(y)), "x2": .number(Double(x2)), "y2": .number(Double(y2)), "color": .string(color.rawValue)])
                result = DeviceDiagnosticResult(text: "设备已确认绘制线段")
            case .rectangle(let x, let y, let width, let height, let color, let filled):
                try validatePoint(x, y, color: color)
                guard let display = capabilities.display, width > 0, height > 0,
                      width <= display.width - x, height <= display.height - y else { throw DeviceArchitectureError.invalidParameter("矩形越界") }
                _ = try await session.request("display.rect", payload: ["x": .number(Double(x)), "y": .number(Double(y)), "width": .number(Double(width)), "height": .number(Double(height)), "color": .string(color.rawValue), "filled": .bool(filled)])
                result = DeviceDiagnosticResult(text: "设备已确认绘制矩形")
            case .brightness(let value):
                guard (0...255).contains(value) else { throw DeviceArchitectureError.invalidParameter("亮度范围为 0…255") }
                _ = try await session.request("display.brightness", payload: ["value": .number(Double(value))])
                result = DeviceDiagnosticResult(text: "设备已确认亮度 \(value)")
            }
            try verifyCompletion(epoch)
            captureSessionHistory()
            return result
        } catch {
            captureSessionHistory()
            let failure = normalized(error)
            if generation == epoch { operationError = failure.localizedDescription }
            throw failure
        }
    }
    public func clearLogs() { session.clearLogs(); logs.removeAll(); seenLogs.removeAll() }
    public func subscribeUpdates(_ observer: @escaping @MainActor (DeviceAdapterUpdate) -> Void) throws -> UUID {
        try updates.subscribe(observer)
    }
    public func unsubscribeUpdates(_ token: UUID) { updates.unsubscribe(token) }
    public func exportLogs() -> String {
        captureSessionHistory()
        let summary = session.exportLogs().components(separatedBy: "\n").prefix(3).joined(separator: "\n")
        return summary + "\ndevice_id=\(descriptor.id.uuidString)\n" + logs.map {
            "[\($0.source.deviceID.uuidString) generation=\($0.source.generation) \($0.source.isMock ? "MOCK" : "REAL")] \($0.entry.line)"
        }.joined(separator: "\n")
    }

    private func verifyCompletion(_ epoch: UInt64) throws {
        try CapabilityValidation.checkCancellation()
        guard generation == epoch, state == .ready else { throw DeviceArchitectureError.notConnected(descriptor.id) }
    }
    private func validatePoint(_ x: Int, _ y: Int, color: DisplayColor) throws {
        guard let display = capabilities.display else { throw DeviceArchitectureError.unsupportedCapability(.display) }
        guard (0..<display.width).contains(x), (0..<display.height).contains(y), display.supportedColors.contains(color) else {
            throw DeviceArchitectureError.invalidParameter("坐标或颜色不符合显示能力")
        }
    }
    private func normalized(_ error: Error) -> DeviceArchitectureError {
        if let error = error as? DeviceArchitectureError { return error }
        if error is CancellationError { return .cancelled }
        if let error = error as? LabError {
            switch error {
            case .cancelled: return .cancelled
            case .notReady, .disconnected: return .notConnected(descriptor.id)
            case .queueFull: return .busy
            default: break
            }
        }
        return .deviceFailure(error.localizedDescription)
    }
    private func observeSession() {
        withObservationTracking {
            _ = session.state; _ = session.logs; _ = session.buttonEvents; _ = session.samples
        } onChange: { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                self.captureSessionHistory()
                self.resolveConnectionWaiter()
                self.observeSession()
            }
        }
    }
    private func resolveConnectionWaiter() {
        guard connectionWaiter != nil else { return }
        switch state {
        case .ready: finishConnection(.success(()))
        case .failed(let message): finishConnection(.failure(DeviceArchitectureError.deviceFailure(message)))
        case .idle: finishConnection(.failure(DeviceArchitectureError.cancelled))
        default: break
        }
    }
    private func finishConnection(_ result: Result<Void, Error>) {
        let continuation = connectionWaiter?.continuation
        connectionWaiter = nil
        continuation?.resume(with: result)
    }
    private func cancelConnection(token: UUID) {
        guard connectionAttempt == token else { return }
        disconnect()
    }
    private func source(_ epoch: UInt64) -> DeviceEventSource {
        DeviceEventSource(deviceID: descriptor.id, generation: epoch, isMock: descriptor.isMock)
    }
    private func appendEvent(_ event: CapabilityEvent, epoch: UInt64) {
        let value = SourcedDeviceEvent(source: source(epoch), event: event)
        events.append(value)
        if events.count > 300 { events.removeFirst(events.count - 300) }
        updates.publish(.event(value))
    }
    private func captureSessionHistory() {
        // A suspended older operation may resume after a new connection starts.
        // Any still-uncollected Session history belongs to the tap's current epoch;
        // history from the previous link was captured synchronously at disconnect.
        let origin = source(sourceGeneration)
        for entry in session.logs where !seenLogs.contains(entry.id) {
            logs.append(SourcedDeviceLog(source: origin, entry: entry))
        }
        seenLogs = Set(session.logs.map(\.id))
        if logs.count > 300 { logs.removeFirst(logs.count - 300) }
        var newEvents: [SourcedDeviceEvent] = []
        for value in session.buttonEvents where !seenButtons.contains(value.id) {
            newEvents.append(SourcedDeviceEvent(id: value.id, source: origin, receivedAt: value.receivedAt, event: .buttonPressed(value)))
        }
        seenButtons = Set(session.buttonEvents.map(\.id))
        for value in session.samples where !seenSamples.contains(value.id) {
            newEvents.append(SourcedDeviceEvent(id: value.id, source: origin, receivedAt: value.receivedAt, event: .acceleration(value)))
        }
        seenSamples = Set(session.samples.map(\.id))
        // exportLogs can be read from a SwiftUI body. Even appending an empty
        // array fires Observation, so a read with no new events must stay a read.
        if !newEvents.isEmpty {
            events.append(contentsOf: newEvents)
            if events.count > 300 { events.removeFirst(events.count - 300) }
        }
        // Mark every collected ID before notifying: a callback may disconnect and
        // synchronously re-enter this method. It must never see these IDs as new.
        publishConnectionIfChanged()
        for value in newEvents { updates.publish(.event(value)) }
    }
    private func readBattery(epoch: UInt64) async throws -> Int {
        do {
            let response = try await session.request("device.battery")
            try verifyCompletion(epoch)
            guard let percent = response.payload["percent"]?.integer, (0...100).contains(percent) else {
                throw DeviceArchitectureError.deviceFailure("设备电量读数无效")
            }
            batterySample = (epoch, percent)
            return percent
        } catch {
            if generation == epoch && !Task.isCancelled { batterySample = nil }
            throw error
        }
    }

    private func updateBatteryMonitor() {
        batteryMonitor?.cancel()
        batteryMonitor = nil
        batterySample = nil
        guard state == .ready, capabilities.battery else { return }
        let epoch = generation
        batteryMonitor = Task { @MainActor [weak self] in
            while !Task.isCancelled, self?.generation == epoch, self?.state == .ready {
                // The monitor owns no transport callback and never queues a second refresh.
                // A failed read clears the value. User-initiated blocks propagate their error.
                _ = try? await self?.readBattery(epoch: epoch)
                do { try await Task.sleep(for: .seconds(60)) } catch { return }
            }
        }
    }

    private func publishConnectionIfChanged() {
        guard state != publishedState || generation != publishedGeneration else { return }
        publishedState = state; publishedGeneration = generation
        updateBatteryMonitor()
        updates.publish(.connectionChanged(state: publishedState, generation: publishedGeneration))
    }
}

/// A pass-through tap captures provenance at delivery time. The existing Session
/// still owns all framing, matching, timeout and reconnect behavior.
@MainActor private final class SourceCapturingTransport: LabTransport {
    var onEvent: ((TransportEvent) -> Void)?
    var beforeDisconnect: (() -> Void)?
    var beforeConnect: ((UInt64) -> Void)?
    var didDeliver: ((TransportEvent) -> Void)?
    private let inner: any LabTransport
    init(inner: any LabTransport) {
        self.inner = inner
        inner.onEvent = { [weak self] event in
            guard let self else { return }
            self.onEvent?(event)
            self.didDeliver?(event)
        }
    }
    func startScan() { inner.startScan() }
    func stopScan() { inner.stopScan() }
    func connect(to device: DeviceDescriptor, generation: UInt64) {
        beforeConnect?(generation)
        inner.connect(to: device, generation: generation)
    }
    func disconnect() { beforeDisconnect?(); inner.disconnect() }
    func send(_ data: Data, generation: UInt64) async throws { try await inner.send(data, generation: generation) }
}
private extension TransportEvent {
    var connectionGeneration: UInt64? {
        switch self {
        case .discovering(let generation), .connected(let generation), .data(_, let generation),
             .disconnected(_, let generation), .failed(_, let generation): return generation
        case .discovered, .unavailable: return nil
        }
    }
}

private extension DisplayTool {
    var command: String {
        switch self {
        case .pixel: return "display.pixel"
        case .line: return "display.line"
        case .rectangle: return "display.rect"
        case .brightness: return "display.brightness"
        }
    }
}

private extension DisplayAction {
    // Reuse the same validated, acknowledged wire path as the console.
    var diagnosticRequest: DeviceDiagnosticRequest {
        switch self {
        case .pixel(let x, let y, let color): return .pixel(x: x, y: y, color: color)
        case .line(let x, let y, let x2, let y2, let color):
            return .line(x: x, y: y, x2: x2, y2: y2, color: color)
        case .rectangle(let x, let y, let w, let h, let color, let filled):
            return .rectangle(x: x, y: y, width: w, height: h, color: color, filled: filled)
        case .brightness(let value): return .brightness(value)
        }
    }
}
