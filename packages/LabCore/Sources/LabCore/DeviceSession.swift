import Foundation
import Observation

/// UI、请求队列和连接状态统一由 MainActor 管理；Transport 不知道任何业务指令。
@Observable @MainActor public final class DeviceSession {
    public private(set) var state: ConnectionState = .idle
    public private(set) var devices: [DeviceDescriptor] = []
    public private(set) var selectedDevice: DeviceDescriptor?
    public private(set) var info: DeviceInfo?
    public private(set) var logs: [LogEntry] = []
    public private(set) var samples: [IMUSample] = []
    public private(set) var buttonEvents: [ButtonEvent] = []
    public private(set) var buttonCount = 0
    public private(set) var isStreaming = false
    public private(set) var lastError: String?
    public private(set) var lastRoundTripMilliseconds: Double?
    public private(set) var totalSampleCount = 0
    public private(set) var missingSampleCount = 0
    public private(set) var duplicateOrOutOfOrderSampleCount = 0
    public private(set) var samplingElapsed: TimeInterval = 0
    public var totalReceivedSampleRate: Double { samplingElapsed > 0 ? Double(totalSampleCount) / samplingElapsed : 0 }
    public private(set) var targetSampleRate = 10
    public private(set) var experimentInterrupted = false
    public private(set) var errorCount = 0
    public var receivedSampleRate: Double {
        guard let first = samples.first, let last = samples.last, samples.count > 1 else { return 0 }
        let elapsed = last.receivedMonotonic - first.receivedMonotonic
        return elapsed > 0 ? Double(samples.count - 1) / elapsed : 0
    }
    public var pendingRequestCount: Int { queued.count + (active == nil ? 0 : 1) }
    public var connectionGeneration: UInt64 { generation }

    @ObservationIgnored private let transport: any LabTransport
    @ObservationIgnored private let now: () -> TimeInterval
    @ObservationIgnored private var decoder = FrameDecoder()
    @ObservationIgnored private var generation: UInt64 = 0
    @ObservationIgnored private var phaseDeadline: TimeInterval?
    @ObservationIgnored private var reconnectAt: TimeInterval?
    @ObservationIgnored private var retryAttempt = 0
    @ObservationIgnored private var userDisconnected = true
    @ObservationIgnored private var foreground = true
    @ObservationIgnored private var streamID: String?
    @ObservationIgnored private var previousSequence: UInt32?
    @ObservationIgnored private var samplingStartedAt: TimeInterval?
    @ObservationIgnored private var active: Pending?
    @ObservationIgnored private var queued: [Pending] = []
    @ObservationIgnored private var timerTask: Task<Void, Never>?
    @ObservationIgnored private var sendTask: Task<Void, Never>?

    private final class Pending {
        let message: WireMessage
        let continuation: CheckedContinuation<WireMessage, Error>
        let deadline: TimeInterval
        let startedAt: TimeInterval
        var sendFinished = false
        var response: WireMessage?
        init(message: WireMessage, continuation: CheckedContinuation<WireMessage, Error>, now: TimeInterval) {
            self.message = message; self.continuation = continuation; deadline = now + 3; startedAt = now
        }
    }
    public init(transport: any LabTransport, automaticallyTick: Bool = true,
                now: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }) {
        self.transport = transport; self.now = now
        transport.onEvent = { [weak self] event in self?.receive(event) }
        if automaticallyTick {
            timerTask = Task { @MainActor [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(for: .milliseconds(50))
                    guard let self else { return }
                    self.tick()
                }
            }
        }
    }
    deinit { timerTask?.cancel(); sendTask?.cancel() }

    public func scan() {
        disconnect()
        devices = []; lastError = nil
        transition(.scanning); phaseDeadline = now() + 10
        transport.startScan()
    }
    public func stopScan() {
        transport.stopScan()
        if state == .scanning { phaseDeadline = nil; transition(.idle) }
    }
    public func connect(to device: DeviceDescriptor) {
        disconnect()
        selectedDevice = device; userDisconnected = false; retryAttempt = 0; lastError = nil; lastRoundTripMilliseconds = nil
        beginConnection()
    }
    public func disconnect() {
        userDisconnected = true; reconnectAt = nil; retryAttempt = 0; phaseDeadline = nil
        clearLink(error: LabError.cancelled)
        transition(.idle)
    }
    public func setForeground(_ value: Bool) {
        foreground = value
        if !value {
            let wasActive = state != .idle
            disconnect()
            if wasActive { lastError = "App 已进入后台，实验已停止；返回后请手动连接" }
        }
    }
    private func beginConnection() {
        guard foreground, !userDisconnected, let selectedDevice else { return }
        reconnectAt = nil; decoder.reset(); generation &+= 1
        transition(.connecting); phaseDeadline = now() + 10
        transport.connect(to: selectedDevice, generation: generation)
    }

    /// 测试使用可控时钟调用 tick；App 每 50ms 调一次，不依赖长 sleep 测试超时。
    public func tick() {
        let t = now()
        updateSamplingElapsed()
        do { try decoder.checkTimeout(now: t) }
        catch { failLink(error.localizedDescription, retry: false); return }
        if let active, t >= active.deadline {
            let error = LabError.timeout(active.message.command ?? "request")
            if !active.sendFinished { failLink(error.localizedDescription, retry: false); return }
            finishActive(.failure(error))
        }
        let expired = queued.filter { t >= $0.deadline }
        queued.removeAll { t >= $0.deadline }
        for pending in expired { pending.continuation.resume(throwing: LabError.timeout(pending.message.command ?? "queued request")) }
        if let phaseDeadline, t >= phaseDeadline {
            self.phaseDeadline = nil
            if state == .scanning { transport.stopScan(); transition(.idle); log("STATE", type: "scan", message: "扫描已结束（10 秒）") }
            else { failLink("连接 / 服务发现超时", retry: true) }
        }
        if let reconnectAt, t >= reconnectAt { beginConnection() }
    }

    public func request(_ command: String, payload: [String: JSONValue] = [:]) async throws -> WireMessage {
        try Task.checkCancellation()
        let id = UUID().uuidString
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                guard !Task.isCancelled else { continuation.resume(throwing: LabError.cancelled); return }
                guard state == .ready || (state == .discovering && command == "device.info") else {
                    continuation.resume(throwing: LabError.notReady); return
                }
                guard pendingRequestCount < 8 else { continuation.resume(throwing: LabError.queueFull); return }
                if let info, !info.supports(command) {
                    continuation.resume(throwing: LabError.device("unsupported_command", "设备未声明能力 \(command)")); return
                }
                let message = WireMessage(type: "request", id: id, command: command, payload: payload)
                queued.append(Pending(message: message, continuation: continuation, now: now()))
                pump()
            }
        } onCancel: { [weak self] in
            Task { @MainActor in self?.cancelRequest(id) }
        }
    }
    private func pump() {
        guard active == nil, !queued.isEmpty else { return }
        let pending = queued.removeFirst(); active = pending
        let expectedGeneration = generation
        sendTask = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let frame = try FrameCodec.encode(pending.message)
                self.log("TX", id: pending.message.id, type: "request", message: "\(pending.message.command ?? "") \(String(decoding: frame.dropFirst(2), as: UTF8.self))", summary: pending.message.command)
                try await self.transport.send(frame, generation: expectedGeneration)
                guard self.generation == expectedGeneration, self.active === pending else { return }
                pending.sendFinished = true
                if let response = pending.response { self.complete(response) }
            } catch {
                guard self.generation == expectedGeneration, self.active === pending else { return }
                self.failLink("写入失败：\(error.localizedDescription)", retry: false)
            }
        }
    }
    private func cancelRequest(_ id: String) {
        if let active, active.message.id == id {
            if !active.sendFinished { failLink("发送过程中取消，清理可能的半帧", retry: false) }
            else { finishActive(.failure(LabError.cancelled)) }
        } else if let index = queued.firstIndex(where: { $0.message.id == id }) {
            queued.remove(at: index).continuation.resume(throwing: LabError.cancelled)
        }
    }
    private func complete(_ message: WireMessage) {
        guard let active else { return }
        if message.ok == true {
            if active.message.command == "ping" { lastRoundTripMilliseconds = max(0, (now() - active.startedAt) * 1000) }
            finishActive(.success(message))
        } else {
            finishActive(.failure(LabError.device(message.error?.code ?? "internal", message.error?.message ?? "未知设备错误")))
        }
    }
    private func finishActive(_ result: Result<WireMessage, Error>) {
        guard let pending = active else { return }
        active = nil; sendTask = nil
        if case .failure(let error) = result {
            errorCount += 1
            lastError = error.localizedDescription
            log("ERROR", id: pending.message.id, type: "request", message: error.localizedDescription)
        }
        pending.continuation.resume(with: result)
        pump()
    }

    public func sendText(_ text: String, color: String = "white") async throws {
        _ = try await request("display.text", payload: ["text": .string(text), "color": .string(color)])
    }
    public func clearDisplay() async throws { _ = try await request("display.clear") }
    public func startIMU(hz: Int = 10) async throws {
        let expectedGeneration = generation
        let response = try await request("imu.start", payload: ["hz": .number(Double(hz))])
        guard generation == expectedGeneration, state == .ready else { throw LabError.disconnected("采集确认后连接已改变") }
        guard let stream = response.payload["stream"]?.string, stream == response.id,
              let acceptedHz = response.payload["hz"]?.integer, (1...20).contains(acceptedHz) else {
            failLink("imu.start 响应缺少正确 stream/hz", retry: false)
            throw LabError.protocolViolation("无效采集响应")
        }
        streamID = stream; previousSequence = nil; samples = []; totalSampleCount = 0; missingSampleCount = 0
        duplicateOrOutOfOrderSampleCount = 0; samplingElapsed = 0; samplingStartedAt = now()
        targetSampleRate = acceptedHz; isStreaming = true; experimentInterrupted = false
    }
    public func stopIMU() async throws {
        // 先关闭接收门，再等待停止确认；旧流即使延迟到达也不再更新图表。
        updateSamplingElapsed()
        isStreaming = false; streamID = nil
        _ = try await request("imu.stop")
    }
    @discardableResult public func ping() async throws -> Double {
        _ = try await request("ping")
        return lastRoundTripMilliseconds ?? 0
    }
    public func clearLogs() { logs.removeAll() }
    public func exportLogs() -> String {
        let mode = selectedDevice?.isMock == true ? "MOCK / 模拟设备" : "REAL BLE / 真实设备入口（不代表真机验收通过）"
        let summary = "Pocket Lab v0.1 | \(mode)\nstate=\(state.label) target_hz=\(targetSampleRate) received=\(totalSampleCount) missing_seq=\(missingSampleCount) duplicate_or_out_of_order=\(duplicateOrOutOfOrderSampleCount) elapsed_s=\(samplingElapsed) actual_hz=\(totalReceivedSampleRate) button_count=\(buttonCount) error_count=\(errorCount) ping_ms=\(lastRoundTripMilliseconds.map(String.init(describing:)) ?? "NOT MEASURED")\n日志仅保留最近 300 条；累计采样指标独立保留。\n"
        return summary + logs.map(\.line).joined(separator: "\n")
    }

    private func receive(_ event: TransportEvent) {
        switch event {
        case .discovered(let device):
            guard state == .scanning else { return }
            if !devices.contains(where: { $0.id == device.id }) { devices.append(device) }
        case .unavailable(let availability):
            userDisconnected = true; reconnectAt = nil
            clearLink(error: LabError.disconnected(availability.message))
            lastError = availability.message; transition(.failed(availability.message))
        case .discovering(let receivedGeneration):
            guard receivedGeneration == generation, state == .connecting else { return }
            transition(.discovering); phaseDeadline = now() + 10
        case .connected(let receivedGeneration):
            guard receivedGeneration == generation, !userDisconnected,
                  state == .connecting || state == .discovering else { return }
            transition(.discovering); phaseDeadline = nil
            Task { @MainActor [weak self] in await self?.handshake(generation: receivedGeneration) }
        case .data(let data, let receivedGeneration):
            guard receivedGeneration == generation, !userDisconnected, state == .discovering || state == .ready else { return }
            do {
                for message in try decoder.feed(data, now: now()) { try handle(message) }
            } catch { failLink(error.localizedDescription, retry: false) }
        case .disconnected(let reason, let receivedGeneration), .failed(let reason, let receivedGeneration):
            guard receivedGeneration == generation, !userDisconnected else { return }
            failLink(reason, retry: true)
        }
    }
    private func handshake(generation expectedGeneration: UInt64) async {
        do {
            let response = try await request("device.info")
            guard generation == expectedGeneration, !userDisconnected else { return }
            let required: Set<String> = ["device.info", "ping", "display.text", "display.clear", "button.pressed"]
            let capabilities = response.payload["capabilities"]?.array?.compactMap(\.string) ?? []
            guard response.payload["protocol"]?.integer == 1,
                  response.payload["max_message"]?.integer == FrameCodec.maximumPayload,
                  required.isSubset(of: Set(capabilities)),
                  let model = response.payload["model"]?.string,
                  let firmware = response.payload["firmware"]?.string else {
                throw LabError.protocolViolation("设备版本或能力不兼容")
            }
            info = DeviceInfo(model: model, firmware: firmware, capabilities: capabilities, isMock: selectedDevice?.isMock ?? false)
            phaseDeadline = nil; retryAttempt = 0; lastError = nil; transition(.ready)
        } catch {
            guard generation == expectedGeneration, !userDisconnected else { return }
            failLink("握手失败：\(error.localizedDescription)", retry: true)
        }
    }
    private func handle(_ message: WireMessage) throws {
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let encoded = try encoder.encode(message)
        let summary: String?
        if message.type == "response" {
            let command = active?.message.id == message.id ? active?.message.command : nil
            let status = message.ok == true ? "收到成功响应" : (message.error?.message ?? "收到响应")
            summary = [command, status].compactMap { $0 }.joined(separator: " · ")
        } else {
            switch message.event {
            case "imu.sample": summary = "加速度采样 #\(message.seq.map(String.init) ?? "—")"
            case "button.pressed": summary = "按键 \(message.payload["button"]?.string ?? "—")"
            default: summary = message.event
            }
        }
        log("RX", id: message.id, type: message.type, message: String(decoding: encoded, as: UTF8.self),
            summary: summary, isFailure: message.ok == false)
        if message.type == "response" {
            guard let active, active.message.id == message.id, active.response == nil else {
                log("IGNORED", id: message.id, type: "response", message: "重复、未知或过期响应")
                return
            }
            active.response = message
            if active.sendFinished { complete(message) }
            return
        }
        guard message.type == "event" else { throw LabError.protocolViolation("手机端不接收 request") }
        guard state == .ready else { return }
        switch message.event {
        case "button.pressed":
            guard let button = message.payload["button"]?.string, ["A", "B"].contains(button),
                  let seq = message.seq, let ms = message.deviceMS else { throw LabError.protocolViolation("无效按键事件") }
            buttonCount += 1
            buttonEvents.append(ButtonEvent(id: UUID(), button: button, sequence: seq, deviceMilliseconds: ms, receivedAt: Date()))
            if buttonEvents.count > 120 { buttonEvents.removeFirst(buttonEvents.count - 120) }
        case "imu.sample":
            guard isStreaming, message.payload["stream"]?.string == streamID else { return }
            guard let ax = message.payload["ax"]?.number, let ay = message.payload["ay"]?.number, let az = message.payload["az"]?.number,
                  ax.isFinite, ay.isFinite, az.isFinite, message.payload["unit"]?.string == "g",
                  let seq = message.seq, let ms = message.deviceMS else { throw LabError.protocolViolation("无效 IMU 样本") }
            if let previousSequence {
                let delta = seq &- previousSequence
                guard delta > 0 && delta < 0x80000000 else { duplicateOrOutOfOrderSampleCount += 1; return }
                missingSampleCount += Int(delta - 1)
            }
            previousSequence = seq; totalSampleCount += 1
            updateSamplingElapsed()
            samples.append(IMUSample(id: UUID(), sequence: seq, deviceMilliseconds: ms, receivedAt: Date(), receivedMonotonic: now(), ax: ax, ay: ay, az: az, unit: "g"))
            if samples.count > 120 { samples.removeFirst(samples.count - 120) }
        default: log("IGNORED", type: "event", message: "未知扩展事件 \(message.event ?? "")")
        }
    }
    private func failLink(_ reason: String, retry: Bool) {
        errorCount += 1
        clearLink(error: LabError.disconnected(reason))
        lastError = reason
        if retry, foreground, !userDisconnected, selectedDevice != nil, retryAttempt < 3 {
            retryAttempt += 1
            reconnectAt = now() + [1.0, 2.0, 4.0][retryAttempt - 1]
            transition(.reconnecting(retryAttempt))
        } else {
            reconnectAt = nil
            transition(.failed(reason))
        }
    }
    private func clearLink(error: Error) {
        // 先改 generation，再调用底层断开；同步/延迟旧回调均会被隔离。
        generation &+= 1; decoder.reset(); phaseDeadline = nil
        sendTask?.cancel(); sendTask = nil
        let abandoned = (active.map { [$0] } ?? []) + queued
        active = nil; queued = []
        for pending in abandoned { pending.continuation.resume(throwing: error) }
        updateSamplingElapsed()
        if isStreaming { experimentInterrupted = true }
        isStreaming = false; streamID = nil; previousSequence = nil; info = nil
        transport.stopScan(); transport.disconnect()
    }
    private func updateSamplingElapsed() {
        guard isStreaming, let samplingStartedAt else { return }
        samplingElapsed = max(0, now() - samplingStartedAt)
    }
    private func transition(_ next: ConnectionState) {
        state = next
        switch next {
        case .reconnecting:
            let summary = lastError.map { next.label + " · " + $0 }
            log("STATE", type: "connection", message: next.label, summary: summary, isFailure: true)
        case .failed:
            log("STATE", type: "connection", message: next.label, isFailure: true)
        default:
            log("STATE", type: "connection", message: next.label)
        }
    }
    private func log(_ direction: String, id: String? = nil, type: String, message: String,
                     summary: String? = nil, isFailure: Bool = false) {
        logs.append(LogEntry(id: UUID(), timestamp: Date(), direction: direction, messageID: id, type: type,
                             message: message, summary: summary, isFailure: isFailure))
        if logs.count > 300 { logs.removeFirst(logs.count - 300) }
    }
}
