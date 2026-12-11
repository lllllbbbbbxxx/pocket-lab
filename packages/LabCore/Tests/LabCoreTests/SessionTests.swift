import XCTest
@testable import LabCore

@MainActor final class SessionTests: XCTestCase {
    final class Clock { var time: TimeInterval = 100 }
    struct Rig {
        let clock: Clock
        let mock: MockTransport
        let session: DeviceSession
    }
    func makeRig() -> Rig {
        let clock = Clock()
        let mock = MockTransport(automaticallyGenerateIMU: false, now: { clock.time })
        return Rig(clock: clock, mock: mock, session: DeviceSession(transport: mock, automaticallyTick: false, now: { clock.time }))
    }
    func drain() async { for _ in 0..<50 { await Task.yield() } }
    func ready(_ rig: Rig, file: StaticString = #filePath, line: UInt = #line) async {
        rig.session.scan()
        XCTAssertEqual(rig.session.devices, [rig.mock.device], file: file, line: line)
        rig.session.connect(to: rig.mock.device)
        await drain()
        XCTAssertEqual(rig.session.state, .ready, file: file, line: line)
    }
    func assertFailure<T>(_ task: Task<T, Error>, file: StaticString = #filePath, line: UInt = #line) async {
        do { _ = try await task.value; XCTFail("Expected failure", file: file, line: line) } catch {}
    }
    func testT01ReadyOnlyAfterHandshakeAndCapabilities() async {
        let rig = makeRig(); rig.mock.holdResponses = true
        rig.session.connect(to: rig.mock.device); await drain()
        XCTAssertEqual(rig.session.state, .discovering)
        XCTAssertNil(rig.session.info)
        rig.mock.releaseResponses(); await drain()
        XCTAssertEqual(rig.session.state, .ready)
        XCTAssertTrue(rig.session.info?.supports("display.text") == true)
        XCTAssertEqual(rig.mock.receivedRequests.first?.command, "device.info")
        rig.session.disconnect()
        rig.mock.holdResponses = false; rig.mock.capabilities.removeAll { $0 == "ping" }
        rig.session.connect(to: rig.mock.device); await drain()
        XCTAssertNotEqual(rig.session.state, .ready)
        XCTAssertTrue(rig.session.lastError?.contains("不兼容") == true)
    }
    func testT02UnavailableAndFiniteScan() async {
        for availability in [TransportAvailability.poweredOff, .unauthorized, .unsupported] {
            let rig = makeRig(); rig.mock.availability = availability; rig.session.scan()
            XCTAssertEqual(rig.session.state, .failed(availability.message))
            XCTAssertEqual(rig.session.lastError, availability.message)
            rig.clock.time += 100; rig.session.tick()
            XCTAssertEqual(rig.mock.connectCount, 0)
        }
        let rig = makeRig(); rig.session.scan(); rig.clock.time += 10; rig.session.tick()
        XCTAssertEqual(rig.session.state, .idle)
    }
    func testT03CancelConnectingIgnoresLateCallbacks() async {
        let rig = makeRig(); rig.mock.automaticallyConnect = false
        rig.session.connect(to: rig.mock.device)
        let old = rig.mock.generation
        XCTAssertEqual(rig.session.state, .connecting)
        rig.session.disconnect()
        rig.mock.finishConnection(generation: old); await drain()
        XCTAssertEqual(rig.session.state, .idle)
        XCTAssertTrue(rig.mock.receivedRequests.isEmpty)
    }
    func testT04UnexpectedDisconnectFailsRequestAndRehandshakesWithoutReplay() async throws {
        let rig = makeRig(); await ready(rig)
        try await rig.session.startIMU()
        rig.mock.holdResponses = true
        let pending = Task { try await rig.session.ping() }; await drain()
        rig.mock.simulateDisconnect()
        await assertFailure(pending)
        XCTAssertFalse(rig.session.isStreaming); XCTAssertTrue(rig.session.experimentInterrupted)
        XCTAssertEqual(rig.session.state, .reconnecting(1))
        rig.mock.holdResponses = false; rig.clock.time += 1; rig.session.tick(); await drain()
        XCTAssertEqual(rig.session.state, .ready)
        XCTAssertFalse(rig.session.isStreaming)
        XCTAssertEqual(rig.mock.receivedRequests.filter { $0.command == "device.info" }.count, 2)
        XCTAssertEqual(rig.mock.receivedRequests.filter { $0.command == "imu.start" }.count, 1)
        XCTAssertEqual(rig.mock.receivedRequests.filter { $0.command == "ping" }.count, 1)
    }
    func testT04FiniteOneTwoFourSecondRetriesAndPhaseTimeout() async {
        let rig = makeRig(); rig.mock.connectionAlwaysFails = true
        rig.session.connect(to: rig.mock.device)
        XCTAssertEqual(rig.session.state, .reconnecting(1))
        for (index, delay) in [1.0, 2.0, 4.0].enumerated() {
            rig.clock.time += delay - 0.01; rig.session.tick()
            XCTAssertEqual(rig.mock.connectCount, index + 1)
            rig.clock.time += 0.01; rig.session.tick()
        }
        guard case .failed = rig.session.state else { return XCTFail("retry exhaustion must fail") }
        XCTAssertEqual(rig.mock.connectCount, 4)
        rig.clock.time += 100; rig.session.tick(); XCTAssertEqual(rig.mock.connectCount, 4)
        let waiting = makeRig(); waiting.mock.automaticallyConnect = false
        waiting.session.connect(to: waiting.mock.device); waiting.clock.time += 10; waiting.session.tick()
        XCTAssertEqual(waiting.session.state, .reconnecting(1))
    }
    func testT05ActiveDisconnectAndBackgroundNeverReconnect() async {
        let rig = makeRig(); await ready(rig)
        rig.session.disconnect(); rig.clock.time += 100; rig.session.tick()
        XCTAssertEqual(rig.session.state, .idle); XCTAssertEqual(rig.mock.connectCount, 1)
        rig.session.connect(to: rig.mock.device); await drain()
        rig.mock.simulateDisconnect(); rig.session.setForeground(false)
        rig.clock.time += 100; rig.session.tick()
        XCTAssertEqual(rig.session.state, .idle); XCTAssertEqual(rig.mock.connectCount, 2)
    }
    func testT06NoResponseTimesOutNotSuccess() async {
        let rig = makeRig(); await ready(rig); rig.mock.droppedCommands = ["display.text"]
        let task = Task { try await rig.session.sendText("Hello") }; await drain()
        XCTAssertEqual(rig.session.pendingRequestCount, 1)
        // 外设执行不代表 App 已获设备确认。
        XCTAssertEqual(rig.mock.displayedText, "Hello")
        rig.clock.time += 3; rig.session.tick(); await assertFailure(task)
        XCTAssertTrue(rig.session.lastError?.contains("超时") == true)
        XCTAssertEqual(rig.session.pendingRequestCount, 0)
    }
    func testT07DuplicateUnknownAndExpiredResponsesDoNotMatchNewRequest() async throws {
        let rig = makeRig(); await ready(rig); rig.mock.holdResponses = true
        let first = Task { try await rig.session.ping() }; await drain()
        let oldID = try XCTUnwrap(rig.mock.receivedRequests.last?.id)
        rig.mock.inject(WireMessage(type: "response", id: "unknown", ok: true))
        XCTAssertEqual(rig.session.pendingRequestCount, 1)
        rig.mock.releaseResponses(); _ = try await first.value
        rig.mock.inject(WireMessage(type: "response", id: oldID, ok: true))
        let second = Task { try await rig.session.ping() }; await drain()
        rig.mock.inject(WireMessage(type: "response", id: oldID, ok: true))
        XCTAssertEqual(rig.session.pendingRequestCount, 1)
        rig.clock.time += 3; rig.session.tick(); await assertFailure(second)
        rig.mock.releaseResponses()
        XCTAssertEqual(rig.session.pendingRequestCount, 0)
        XCTAssertGreaterThanOrEqual(rig.session.logs.filter { $0.direction == "IGNORED" }.count, 4)
    }
    func testT09BadFrameAndHalfFrameTimeoutCloseSession() async {
        let rig = makeRig(); await ready(rig)
        rig.mock.injectBytes(Data([0])); rig.clock.time += 2; rig.session.tick()
        guard case .failed = rig.session.state else { return XCTFail("half frame must fail") }
        XCTAssertFalse(rig.mock.isConnected)
        rig.session.connect(to: rig.mock.device); await drain()
        rig.mock.injectBytes(Data([0, 2, 123, 125]))
        guard case .failed = rig.session.state else { return XCTFail("bad JSON must fail") }
        XCTAssertFalse(rig.mock.isConnected)
    }
    func testT10OldFramesCannotPolluteNewConnection() async throws {
        let rig = makeRig(); await ready(rig); let old = rig.mock.generation
        let button = WireMessage(type: "event", event: "button.pressed", seq: 1, deviceMS: 1, payload: ["button": .string("A")])
        let frame = try FrameCodec.encode(button)
        rig.mock.injectBytes(Data(frame.prefix(5)))
        rig.session.disconnect(); rig.session.connect(to: rig.mock.device); await drain()
        rig.mock.injectBytes(Data(frame.dropFirst(5)), generation: old)
        rig.mock.finishConnection(generation: old)
        rig.mock.inject(button, generation: old)
        XCTAssertEqual(rig.session.state, .ready); XCTAssertEqual(rig.session.buttonCount, 0)
        rig.mock.emitButton(); XCTAssertEqual(rig.session.buttonCount, 1)
    }
    func testT11ScreenPingPrimitivesAndRejectedText() async throws {
        let rig = makeRig(); await ready(rig)
        try await rig.session.sendText("Hello", color: "blue")
        XCTAssertEqual(rig.mock.displayedText, "Hello"); XCTAssertEqual(rig.mock.textColor, "blue")
        _ = try await rig.session.ping(); XCTAssertNotNil(rig.session.lastRoundTripMilliseconds)
        _ = try await rig.session.request("display.brightness", payload: ["value": .number(200)])
        XCTAssertEqual(rig.mock.brightness, 200)
        _ = try await rig.session.request("display.pixel", payload: ["x": .number(1), "y": .number(2), "color": .string("red")])
        XCTAssertEqual(rig.mock.drawingCommands.count, 1)
        do { try await rig.session.sendText("你好"); XCTFail("non ASCII must fail") } catch {}
        XCTAssertEqual(rig.mock.displayedText, "Hello")
        XCTAssertEqual(rig.mock.drawingCommands.count, 1, "Rejected text must preserve existing pixels")
        try await rig.session.sendText("New text")
        XCTAssertEqual(rig.mock.displayedText, "New text")
        XCTAssertTrue(rig.mock.drawingCommands.isEmpty, "Text starts with a black screen, matching firmware")
        try await rig.session.startIMU()
        let stream = rig.mock.imuStream
        for command in ["device.info", "ping", "display.clear", "imu.stop"] {
            do {
                _ = try await rig.session.request(command, payload: ["unexpected": .bool(true)])
                XCTFail("\(command) must reject a non-empty payload")
            } catch {
                if let labError = error as? LabError, case .device(let code, _) = labError {
                    XCTAssertEqual(code, "invalid_payload")
                } else { XCTFail("Expected device invalid_payload, got \(error)") }
            }
        }
        XCTAssertEqual(rig.mock.displayedText, "New text", "Invalid clear must not alter screen")
        XCTAssertEqual(rig.mock.imuStream, stream, "Invalid stop must not alter running stream")
        try await rig.session.stopIMU()
        try await rig.session.clearDisplay(); XCTAssertEqual(rig.mock.displayedText, "")
    }
    func testT12ButtonTimeCountAndBoundedLogs() async {
        let rig = makeRig(); await ready(rig)
        let before = Date(); rig.mock.emitButton("B")
        XCTAssertEqual(rig.session.buttonCount, 1)
        XCTAssertEqual(rig.session.buttonEvents.first?.button, "B")
        XCTAssertEqual(rig.session.buttonEvents.first?.deviceMilliseconds, 100_000)
        XCTAssertGreaterThanOrEqual(rig.session.buttonEvents.first?.receivedAt ?? .distantPast, before)
        for _ in 0..<400 { rig.mock.emitButton() }
        XCTAssertEqual(rig.session.logs.count, 300); XCTAssertEqual(rig.session.buttonEvents.count, 120)
        XCTAssertEqual(rig.session.buttonCount, 401)
        XCTAssertTrue(rig.session.exportLogs().contains("button.pressed"))
        rig.session.clearLogs(); XCTAssertTrue(rig.session.logs.isEmpty)
    }
    func testT13IMUUsesReceivedDataBoundedWindowAndIgnoresStoppedStream() async throws {
        let rig = makeRig(); await ready(rig); try await rig.session.startIMU(hz: 10)
        let oldStream = try XCTUnwrap(rig.mock.imuStream)
        for i in 0..<150 {
            rig.clock.time += 0.1; rig.mock.emitIMU(ax: Double(i), ay: -1, az: 1)
        }
        XCTAssertEqual(rig.session.samples.count, 120); XCTAssertEqual(rig.session.totalSampleCount, 150)
        XCTAssertEqual(rig.session.samples.last?.ax, 149)
        XCTAssertEqual(rig.session.receivedSampleRate, 10, accuracy: 0.0001)
        XCTAssertEqual(rig.session.totalReceivedSampleRate, 10, accuracy: 0.0001)
        XCTAssertEqual(rig.session.samplingElapsed, 15, accuracy: 0.0001)
        try await rig.session.stopIMU(); XCTAssertNil(rig.mock.imuStream)
        rig.mock.inject(WireMessage(type: "event", event: "imu.sample", seq: 151, deviceMS: 999, payload: ["ax": .number(99), "ay": .number(0), "az": .number(0), "unit": .string("g"), "stream": .string(oldStream)]))
        XCTAssertEqual(rig.session.totalSampleCount, 150); XCTAssertEqual(rig.session.samples.last?.ax, 149)
        try await rig.session.startIMU()
        rig.mock.inject(WireMessage(type: "event", event: "imu.sample", seq: 152, deviceMS: 1000, payload: ["ax": .number(99), "ay": .number(0), "az": .number(0), "unit": .string("g"), "stream": .string(oldStream)]))
        XCTAssertTrue(rig.session.samples.isEmpty)
    }
    func testT14ConcurrentCommandsWithIMUQueueBoundedAndOrdered() async throws {
        let rig = makeRig(); await ready(rig); try await rig.session.startIMU(); rig.mock.holdResponses = true
        let tasks = (0..<8).map { _ in Task { try await rig.session.ping() } }
        await drain(); XCTAssertEqual(rig.session.pendingRequestCount, 8)
        do { _ = try await rig.session.ping(); XCTFail("ninth request must fail") }
        catch { XCTAssertEqual(error as? LabError, .queueFull) }
        for i in 0..<8 {
            rig.clock.time += 0.1; rig.mock.emitIMU(ax: Double(i), ay: 0, az: 1)
            rig.mock.releaseResponses(); await drain()
        }
        for task in tasks { _ = try await task.value }
        XCTAssertEqual(rig.session.samples.count, 8); XCTAssertEqual(rig.session.pendingRequestCount, 0)
        let ids = rig.mock.receivedRequests.compactMap(\.id)
        XCTAssertEqual(Set(ids).count, ids.count)
    }
    func testResponseBeforeWriteCompletionDoesNotStartNextFrame() async throws {
        let rig = makeRig(); await ready(rig); rig.mock.holdSendCompletion = true
        let first = Task { try await rig.session.ping() }; await drain()
        let second = Task { try await rig.session.clearDisplay() }; await drain()
        XCTAssertEqual(rig.session.pendingRequestCount, 2)
        XCTAssertEqual(rig.mock.receivedRequests.last?.command, "ping")
        rig.mock.completeSend(); _ = try await first.value; try await second.value
        XCTAssertEqual(rig.mock.receivedRequests.last?.command, "display.clear")
    }
    func testCancellationQueuedAndDuringWrite() async {
        let rig = makeRig(); await ready(rig); rig.mock.holdSendCompletion = true
        let first = Task { try await rig.session.ping() }; await drain()
        let second = Task { try await rig.session.clearDisplay() }; await drain()
        second.cancel(); await drain(); await assertFailure(second)
        XCTAssertEqual(rig.session.pendingRequestCount, 1)
        first.cancel(); await drain(); await assertFailure(first)
        XCTAssertFalse(rig.mock.isConnected); XCTAssertEqual(rig.session.pendingRequestCount, 0)
        guard case .failed = rig.session.state else { return XCTFail("partial write cancellation must close link") }
    }
    func testSampleSequenceGapsDuplicatesAndExportedTotals() async throws {
        let rig = makeRig(); await ready(rig); try await rig.session.startIMU()
        let stream = try XCTUnwrap(rig.mock.imuStream)
        func sample(_ seq: UInt32) -> WireMessage {
            WireMessage(type: "event", event: "imu.sample", seq: seq, deviceMS: 5, payload: ["ax": .number(0), "ay": .number(0), "az": .number(1), "unit": .string("g"), "stream": .string(stream)])
        }
        rig.clock.time += 0.1; rig.mock.inject(sample(1))
        rig.clock.time += 0.3; rig.mock.inject(sample(4))
        rig.mock.inject(sample(4)); rig.mock.inject(sample(2))
        XCTAssertEqual(rig.session.totalSampleCount, 2)
        XCTAssertEqual(rig.session.missingSampleCount, 2)
        XCTAssertEqual(rig.session.duplicateOrOutOfOrderSampleCount, 2)
        XCTAssertEqual(rig.session.totalReceivedSampleRate, 5, accuracy: 0.0001)
        try await rig.session.stopIMU()
        let exported = rig.session.exportLogs()
        XCTAssertTrue(exported.contains("MOCK"))
        XCTAssertTrue(exported.contains("received=2 missing_seq=2 duplicate_or_out_of_order=2"))
        XCTAssertTrue(exported.contains("\"ax\":0"))
    }
    func testSamplingRateIncludesSilenceAndFreezesOnStopAndDisconnect() async throws {
        let rig = makeRig(); await ready(rig); try await rig.session.startIMU()
        for _ in 0..<10 { rig.clock.time += 0.1; rig.mock.emitIMU(ax: 0, ay: 0, az: 1) }
        rig.clock.time += 9; rig.session.tick()
        XCTAssertEqual(rig.session.totalSampleCount, 10)
        XCTAssertEqual(rig.session.samplingElapsed, 10, accuracy: 0.0001)
        XCTAssertEqual(rig.session.totalReceivedSampleRate, 1, accuracy: 0.0001)
        rig.clock.time += 10; try await rig.session.stopIMU()
        XCTAssertEqual(rig.session.samplingElapsed, 20, accuracy: 0.0001)
        rig.clock.time += 10; rig.session.tick()
        XCTAssertEqual(rig.session.samplingElapsed, 20, accuracy: 0.0001)
        XCTAssertEqual(rig.session.totalReceivedSampleRate, 0.5, accuracy: 0.0001)
        try await rig.session.startIMU(); rig.clock.time += 5; rig.mock.simulateDisconnect()
        XCTAssertEqual(rig.session.samplingElapsed, 5, accuracy: 0.0001)
        XCTAssertEqual(rig.session.totalReceivedSampleRate, 0)
    }
}
