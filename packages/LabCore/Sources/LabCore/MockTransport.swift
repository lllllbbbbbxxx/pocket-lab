import Foundation

/// 一个会解析真正协议字节的虚拟外设；不接触 UI 或 Session 的状态。
@MainActor public final class MockTransport: LabTransport {
    public var onEvent: ((TransportEvent) -> Void)?
    public let device = DeviceDescriptor(id: UUID(uuidString: "00000000-0000-4000-8000-000000000001")!, name: "StickS3 模拟设备", isMock: true)
    public var availability: TransportAvailability?
    public var automaticallyConnect = true
    public var connectionAlwaysFails = false
    public var droppedCommands: Set<String> = []
    public var holdResponses = false
    public var holdSendCompletion = false
    public var notificationChunkSize = 20
    public var batteryReading: JSONValue = .null
    public var capabilities: [String] = ["device.info", "ping", "display.text", "display.clear", "display.pixel", "display.line", "display.rect", "display.brightness", "button.pressed", "imu.start", "imu.stop", "imu.sample"]
    public private(set) var displayedText = ""
    public private(set) var textColor = "white"
    public private(set) var brightness = 128
    public private(set) var drawingCommands: [WireMessage] = []
    public private(set) var receivedRequests: [WireMessage] = []
    public private(set) var connectCount = 0
    public private(set) var generation: UInt64 = 0
    public private(set) var isConnected = false
    public private(set) var imuStream: String?
    private let automaticallyGenerateIMU: Bool
    private let now: () -> TimeInterval
    private var decoder = FrameDecoder()
    private var imuTask: Task<Void, Never>?
    private var imuSequence: UInt32 = 0
    private var buttonSequence: UInt32 = 0
    private var heldResponses: [WireMessage] = []
    private var sendContinuation: CheckedContinuation<Void, Error>?

    public init(automaticallyGenerateIMU: Bool = true, now: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }) {
        self.automaticallyGenerateIMU = automaticallyGenerateIMU; self.now = now
    }
    deinit { imuTask?.cancel() }
    public func startScan() {
        if let availability { onEvent?(.unavailable(availability)) }
        else { onEvent?(.discovered(device)) }
    }
    public func stopScan() {}
    public func connect(to device: DeviceDescriptor, generation: UInt64) {
        self.generation = generation; connectCount += 1; decoder.reset(); imuSequence = 0; buttonSequence = 0
        if let availability { onEvent?(.unavailable(availability)); return }
        guard device.id == self.device.id else { onEvent?(.failed("模拟设备不存在", generation: generation)); return }
        if connectionAlwaysFails { onEvent?(.failed("注入的连接失败", generation: generation)); return }
        if automaticallyConnect { finishConnection(generation: generation) }
    }
    public func finishConnection(generation: UInt64? = nil) {
        let token = generation ?? self.generation
        if token == self.generation { isConnected = true }
        onEvent?(.discovering(generation: token)); onEvent?(.connected(generation: token))
    }
    public func disconnect() {
        isConnected = false; decoder.reset(); imuStream = nil; imuTask?.cancel(); imuTask = nil; heldResponses = []
        let continuation = sendContinuation; sendContinuation = nil
        continuation?.resume(throwing: LabError.disconnected("模拟连接关闭"))
    }
    public func simulateDisconnect(_ reason: String = "模拟意外断线") {
        let token = generation; disconnect(); onEvent?(.disconnected(reason, generation: token))
    }
    public func simulateUnavailable(_ reason: TransportAvailability) { availability = reason; onEvent?(.unavailable(reason)) }
    public func send(_ data: Data, generation: UInt64) async throws {
        guard generation == self.generation, isConnected else { throw LabError.disconnected("模拟连接不可用") }
        // 写入也以 20 bytes 分片，确保 Mock 不是绕过帧层的 UI 快捷路径。
        for offset in stride(from: 0, to: data.count, by: 20) {
            let chunk = data.subdata(in: offset..<min(offset + 20, data.count))
            for request in try decoder.feed(chunk, now: now()) {
                guard request.type == "request" else { throw LabError.protocolViolation("设备只接收 request") }
                receivedRequests.append(request)
                if receivedRequests.count > 300 { receivedRequests.removeFirst() }
                let response = execute(request)
                if !droppedCommands.contains(request.command ?? "") {
                    if holdResponses { heldResponses.append(response) } else { emit(response) }
                }
            }
        }
        if holdSendCompletion {
            try await withCheckedThrowingContinuation { continuation in sendContinuation = continuation }
        }
    }
    public func completeSend() {
        let continuation = sendContinuation; sendContinuation = nil; holdSendCompletion = false
        continuation?.resume()
    }
    public func releaseResponses() {
        let responses = heldResponses; heldResponses = []
        for response in responses { emit(response) }
    }
    public func inject(_ message: WireMessage, generation: UInt64? = nil) {
        guard let data = try? FrameCodec.encode(message) else { return }
        injectBytes(data, generation: generation)
    }
    public func injectBytes(_ data: Data, generation: UInt64? = nil) {
        onEvent?(.data(data, generation: generation ?? self.generation))
    }
    public func emitButton(_ button: String = "A") {
        guard isConnected else { return }
        buttonSequence &+= 1
        emit(WireMessage(type: "event", event: "button.pressed", seq: buttonSequence, deviceMS: milliseconds,
                         payload: ["button": .string(button)]))
    }
    public func emitIMU(ax: Double, ay: Double, az: Double) {
        guard isConnected, let stream = imuStream else { return }
        imuSequence &+= 1
        emit(WireMessage(type: "event", event: "imu.sample", seq: imuSequence, deviceMS: milliseconds,
                         payload: ["ax": .number(ax), "ay": .number(ay), "az": .number(az), "unit": .string("g"), "stream": .string(stream)]))
    }
    private var milliseconds: UInt64 { UInt64(max(0, now()) * 1000) }
    private func emit(_ message: WireMessage) {
        guard isConnected, let frame = try? FrameCodec.encode(message) else { return }
        let chunkSize = max(1, min(notificationChunkSize, 180))
        for offset in stride(from: 0, to: frame.count, by: chunkSize) {
            onEvent?(.data(frame.subdata(in: offset..<min(offset + chunkSize, frame.count)), generation: generation))
        }
    }
    private func execute(_ request: WireMessage) -> WireMessage {
        var result: [String: JSONValue] = [:]
        func rejected(_ code: String, _ message: String) -> WireMessage {
            WireMessage(type: "response", id: request.id, ok: false, error: WireError(code: code, message: message))
        }
        guard let command = request.command, capabilities.contains(command) else { return rejected("unsupported_command", "unknown command") }
        let p = request.payload
        if ["device.info", "device.battery", "ping", "display.clear", "imu.stop"].contains(command), !p.isEmpty {
            return rejected("invalid_payload", "此指令要求空 payload")
        }
        switch command {
        case "device.battery": result = ["percent": batteryReading]
        case "device.info":
            result = ["protocol": .number(1), "model": .string("StickS3 Simulator"), "firmware": .string("mock-0.1.0"),
                      "capabilities": .array(capabilities.map(JSONValue.string)), "max_message": .number(1024),
                      "imu_available": .bool(true), "display_width": .number(240), "display_height": .number(135)]
        case "ping": result = ["device_ms": .number(Double(milliseconds))]
        case "display.text":
            guard let text = p["text"]?.string, (1...160).contains(text.utf8.count),
                  text.utf8.allSatisfy({ $0 == 10 || (32...126).contains($0) }),
                  let color = p["color"]?.string, validColor(color) else { return rejected("invalid_payload", "要求 1…160 字节 ASCII 和有效颜色") }
            displayedText = text; textColor = color; drawingCommands = []
        case "display.clear": displayedText = ""; drawingCommands = []
        case "display.brightness":
            guard let value = p["value"]?.integer, (0...255).contains(value) else { return rejected("invalid_payload", "brightness 0…255") }
            brightness = value
        case "display.pixel", "display.line", "display.rect":
            guard let x = p["x"]?.integer, let y = p["y"]?.integer, (0..<240).contains(x), (0..<135).contains(y),
                  let color = p["color"]?.string, validColor(color) else { return rejected("invalid_payload", "坐标或颜色非法") }
            if command == "display.line" {
                guard let x2 = p["x2"]?.integer, let y2 = p["y2"]?.integer, (0..<240).contains(x2), (0..<135).contains(y2) else { return rejected("invalid_payload", "终点越界") }
            }
            if command == "display.rect" {
                guard let width = p["width"]?.integer, let height = p["height"]?.integer, width > 0, height > 0,
                      width <= 240 - x, height <= 135 - y, p["filled"]?.bool != nil else { return rejected("invalid_payload", "矩形越界") }
            }
            drawingCommands.append(request); if drawingCommands.count > 120 { drawingCommands.removeFirst() }
        case "imu.start":
            guard let hz = p["hz"]?.integer, (1...20).contains(hz), let id = request.id else { return rejected("invalid_payload", "hz 必须为 1…20 整数") }
            imuStream = id
            result = ["hz": .number(Double(hz)), "stream": .string(id)]
            imuTask?.cancel()
            if automaticallyGenerateIMU {
                imuTask = Task { @MainActor [weak self] in
                    while !Task.isCancelled {
                        do { try await Task.sleep(for: .seconds(1.0 / Double(hz))) } catch { return }
                        guard let self, self.imuStream == id else { return }
                        let angle = Double(self.imuSequence) / 10
                        self.emitIMU(ax: sin(angle) * 0.25, ay: cos(angle * 0.7) * 0.2, az: 1 + sin(angle * 0.4) * 0.05)
                    }
                }
            }
        case "imu.stop": imuStream = nil; imuTask?.cancel(); imuTask = nil
        default: return rejected("unsupported_command", "unknown command")
        }
        return WireMessage(type: "response", id: request.id, ok: true, payload: result)
    }
    private func validColor(_ value: String) -> Bool { ["white", "red", "green", "blue", "yellow"].contains(value) }
}
