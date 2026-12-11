import XCTest
@testable import LabCore

/// Additive architecture contract. These tests intentionally start RED until the
/// new adapters/blocks exist. Existing protocol and 22 regression tests stay intact.
@MainActor final class DeviceArchitectureTests: XCTestCase {
    private final class ManualClock { var time: TimeInterval = 100 }
    private struct StickRig {
        let clock: ManualClock
        let mock: MockTransport
        let adapter: StickS3Adapter
    }
    private struct EInkRig {
        let clock: ManualClock
        let backend: MockEInkDevice
        let adapter: MockEInkAdapter
    }

    /// Two private virtual links can represent two peripherals with the same
    /// model. Only their transport identity changes; real framing, execution,
    /// responses and fault injection remain in the existing MockTransport.
    private final class IdentifiedMockLink: LabTransport {
        var onEvent: ((TransportEvent) -> Void)?
        private let descriptor: DeviceDescriptor
        private let inner: MockTransport
        init(descriptor: DeviceDescriptor, inner: MockTransport) {
            self.descriptor = descriptor; self.inner = inner
            inner.onEvent = { [weak self] event in
                guard let self else { return }
                if case .discovered = event { self.onEvent?(.discovered(self.descriptor)) }
                else { self.onEvent?(event) }
            }
        }
        func startScan() { inner.startScan() }
        func stopScan() { inner.stopScan() }
        func connect(to device: DeviceDescriptor, generation: UInt64) {
            guard device.id == descriptor.id else {
                onEvent?(.failed("Unknown test peripheral", generation: generation)); return
            }
            inner.connect(to: inner.device, generation: generation)
        }
        func disconnect() { inner.disconnect() }
        func send(_ data: Data, generation: UInt64) async throws {
            try await inner.send(data, generation: generation)
        }
    }

    private func stick(_ suffix: String = "0001") -> StickRig {
        let clock = ManualClock()
        let mock = MockTransport(automaticallyGenerateIMU: false, now: { clock.time })
        let id = UUID(uuidString: "10000000-0000-4000-8000-00000000\(suffix)")!
        let descriptor = DeviceDescriptor(id: id, name: "StickS3 模拟设备", isMock: true)
        let adapter = StickS3Adapter(descriptor: descriptor,
            transport: IdentifiedMockLink(descriptor: descriptor, inner: mock),
            automaticallyTick: false, now: { clock.time }, simulateButton: { mock.emitButton($0) })
        return StickRig(clock: clock, mock: mock, adapter: adapter)
    }
    private func eink(manualRefresh: Bool = false) -> EInkRig {
        let clock = ManualClock()
        let backend = MockEInkDevice(automaticallyCompleteRefresh: !manualRefresh, now: { clock.time })
        let descriptor = DeviceDescriptor(id: UUID(uuidString: "20000000-0000-4000-8000-000000000001")!,
                                          name: "Mock E-Ink", isMock: true)
        return EInkRig(clock: clock, backend: backend,
                       adapter: MockEInkAdapter(descriptor: descriptor, backend: backend))
    }
    private func executor(_ adapters: [any DeviceAdapter]) throws -> BlockExecutor {
        let registry = DeviceRegistry()
        for adapter in adapters { try registry.register(adapter) }
        return BlockExecutor(registry: registry)
    }
    private func drain() async { for _ in 0..<50 { await Task.yield() } }
    private func assertError(_ expected: DeviceArchitectureError,
                             file: StaticString = #filePath, line: UInt = #line,
                             operation: () async throws -> Void) async {
        do { try await operation(); XCTFail("Expected \(expected)", file: file, line: line) }
        catch { XCTAssertEqual(error as? DeviceArchitectureError, expected, file: file, line: line) }
    }
    private func assertInvalid(file: StaticString = #filePath, line: UInt = #line,
                               operation: () async throws -> Void) async {
        do { try await operation(); XCTFail("Invalid parameters executed", file: file, line: line) }
        catch {
            guard let typed = error as? DeviceArchitectureError,
                  case .invalidParameter = typed else {
                return XCTFail("Expected invalidParameter, received \(error)", file: file, line: line)
            }
        }
    }
    private func buttonEvents(_ adapter: any DeviceAdapter) -> [SourcedDeviceEvent] {
        adapter.events.filter { if case .buttonPressed = $0.event { return true }; return false }
    }

    func testArchitecture01BlockDefinitionsCarryRequiredMetadata() throws {
        let definitions = BlockCatalog.standard
        let expected: Set<BlockID> = [.displayText, .clearDisplay, .buttonEvents, .startAcceleration, .stopAcceleration]
        XCTAssertTrue(expected.isSubset(of: Set(definitions.map(\.id))))
        XCTAssertEqual(Set(definitions.map(\.id)).count, definitions.count)
        for definition in definitions {
            XCTAssertFalse(definition.name.isEmpty)
            XCTAssertFalse(definition.description.isEmpty)
            XCTAssertFalse(definition.category.isEmpty)
            XCTAssertFalse(definition.output.isEmpty)
            XCTAssertFalse(definition.requiredCapabilities.isEmpty)
            XCTAssertFalse(definition.executionLocations.isEmpty)
            XCTAssertFalse(definition.constraints.isEmpty)
            XCTAssertFalse(definition.resultDescription.isEmpty)
            XCTAssertFalse(definition.errorDescriptions.isEmpty)
        }
        let text = try XCTUnwrap(definitions.first { $0.id == .displayText })
        XCTAssertEqual(text.kind, .action)
        XCTAssertEqual(text.requiredCapabilities, [.display])
        XCTAssertTrue(text.input.contains { $0.name == "text" && $0.required })
        XCTAssertEqual(definitions.first { $0.id == .buttonEvents }?.kind, .trigger)
        XCTAssertEqual(definitions.first { $0.id == .startAcceleration }?.kind, .data)
    }

    func testArchitecture02SameDisplayTextBlockExecutesOnBothBackends() async throws {
        let stick = stick(); let eink = eink()
        try await stick.adapter.connect(); try await eink.adapter.connect()
        let executor = try executor([stick.adapter, eink.adapter])
        let a = try await executor.execute(.displayText, targetID: stick.adapter.descriptor.id,
                                          input: .displayText(text: "Hello", color: .white))
        let b = try await executor.execute(.displayText, targetID: eink.adapter.descriptor.id,
                                          input: .displayText(text: "Hello", color: .black))
        XCTAssertEqual(a.blockID, .displayText); XCTAssertEqual(b.blockID, .displayText)
        XCTAssertEqual(a.targetID, stick.adapter.descriptor.id)
        XCTAssertEqual(b.targetID, eink.adapter.descriptor.id)
        XCTAssertEqual(a.output, .completed); XCTAssertEqual(b.output, .completed)
        XCTAssertEqual(stick.mock.displayedText, "Hello")
        XCTAssertEqual(eink.backend.displayedText, "Hello")
        XCTAssertEqual(stick.mock.receivedRequests.last?.command, "display.text")
        XCTAssertEqual(eink.backend.submittedUpdateCount, 1)
        XCTAssertFalse(eink.adapter.capabilities.display?.supportsClear ?? true)
        XCTAssertTrue(stick.adapter.capabilities.display?.supportsClear == true)
    }

    func testArchitecture03EncodingColorAndByteLimitsRejectBeforeExecution() async throws {
        let stick = stick(); let eink = eink()
        try await stick.adapter.connect(); try await eink.adapter.connect()
        let executor = try executor([stick.adapter, eink.adapter])
        XCTAssertEqual(stick.adapter.capabilities.display?.textEncoding, .ascii)
        XCTAssertEqual(stick.adapter.capabilities.display?.maximumTextBytes, 160)
        XCTAssertEqual(eink.adapter.capabilities.display?.textEncoding, .utf8)
        XCTAssertEqual(eink.adapter.capabilities.display?.supportedColors, [.black, .white])
        XCTAssertEqual(eink.adapter.capabilities.display?.maximumTextBytes, 512)
        _ = try await executor.execute(.displayText, targetID: stick.adapter.descriptor.id,
                                      input: .displayText(text: String(repeating: "a", count: 160), color: .blue))
        let baseline = stick.mock.receivedRequests.count
        for (text, color) in [("你好", DisplayColor.white), (String(repeating: "a", count: 161), .white), ("Hello", .black)] {
            await assertInvalid {
                _ = try await executor.execute(.displayText, targetID: stick.adapter.descriptor.id,
                                              input: .displayText(text: text, color: color))
            }
        }
        XCTAssertEqual(stick.mock.receivedRequests.count, baseline)
        let unicode = String(repeating: "界", count: 170) // 510 UTF-8 bytes, not 170 bytes.
        _ = try await executor.execute(.displayText, targetID: eink.adapter.descriptor.id,
                                      input: .displayText(text: unicode, color: .black))
        XCTAssertEqual(eink.backend.displayedText, unicode)
        eink.clock.time += 1
        for (text, color) in [(String(repeating: "界", count: 171), DisplayColor.black), ("Hello", .red), ("", .black)] {
            await assertInvalid {
                _ = try await executor.execute(.displayText, targetID: eink.adapter.descriptor.id,
                                              input: .displayText(text: text, color: color))
            }
        }
        XCTAssertEqual(eink.backend.submittedUpdateCount, 1)
        XCTAssertEqual(eink.backend.displayedText, unicode)
    }

    func testArchitecture04UnsupportedButtonsAccelerationAndClearNeverExecute() async throws {
        let rig = eink(); try await rig.adapter.connect()
        let executor = try executor([rig.adapter]); let id = rig.adapter.descriptor.id
        XCTAssertNil(rig.adapter.capabilities.buttons); XCTAssertNil(rig.adapter.capabilities.acceleration)
        XCTAssertNil(rig.adapter.motion); XCTAssertFalse(rig.adapter.canSimulateButtons)
        await assertError(.unsupportedCapability(.buttons)) {
            _ = try await executor.execute(.buttonEvents, targetID: id)
        }
        await assertError(.unsupportedCapability(.acceleration)) {
            _ = try await executor.execute(.startAcceleration, targetID: id, input: .sampleRate(10))
        }
        await assertError(.unsupportedCapability(.acceleration)) {
            _ = try await rig.adapter.execute(.startAcceleration(hz: 10))
        }
        await assertError(.unsupportedOperation("clearDisplay")) {
            _ = try await executor.execute(.clearDisplay, targetID: id)
        }
        XCTAssertEqual(rig.backend.submittedUpdateCount, 0)
        XCTAssertTrue(rig.backend.pendingRefreshIDs.isEmpty)
    }

    func testArchitecture05DisconnectedDeviceCannotExecute() async throws {
        let rig = eink(); let executor = try executor([rig.adapter]); let id = rig.adapter.descriptor.id
        await assertError(.notConnected(id)) {
            _ = try await executor.execute(.displayText, targetID: id, input: .displayText(text: "Before", color: .black))
        }
        try await rig.adapter.connect(); rig.adapter.disconnect()
        await assertError(.notConnected(id)) {
            _ = try await executor.execute(.displayText, targetID: id, input: .displayText(text: "After", color: .black))
        }
        XCTAssertEqual(rig.backend.submittedUpdateCount, 0)
    }

    func testArchitecture06RegistryRejectsUnknownAndDuplicateIdentity() async throws {
        let rig = eink(); let registry = DeviceRegistry(); try registry.register(rig.adapter)
        XCTAssertTrue(try registry.adapter(for: rig.adapter.descriptor.id) === rig.adapter)
        do { try registry.register(rig.adapter); XCTFail("Duplicate UUID registered") }
        catch { XCTAssertEqual(error as? DeviceArchitectureError, .duplicateDevice(rig.adapter.descriptor.id)) }
        XCTAssertEqual(registry.devices.count, 1)
        let unknown = UUID(uuidString: "ffffffff-ffff-4fff-8fff-ffffffffffff")!
        let executor = BlockExecutor(registry: registry)
        await assertError(.unknownDevice(unknown)) {
            _ = try await executor.execute(.displayText, targetID: unknown, input: .displayText(text: "Wrong", color: .black))
        }
        XCTAssertEqual(rig.backend.submittedUpdateCount, 0)
    }

    func testArchitecture07SameModelEqualGenerationAndSequenceKeepDeviceSources() async throws {
        let a = stick("0001"); let b = stick("0002"); let third = eink()
        try await a.adapter.connect(); try await b.adapter.connect(); try await third.adapter.connect()
        let registry = DeviceRegistry()
        try registry.register(a.adapter); try registry.register(b.adapter); try registry.register(third.adapter)
        XCTAssertEqual(registry.devices.count, 3)
        XCTAssertEqual(a.adapter.descriptor.name, b.adapter.descriptor.name)
        XCTAssertNotEqual(a.adapter.descriptor.id, b.adapter.descriptor.id)
        XCTAssertEqual(a.adapter.generation, b.adapter.generation)
        a.mock.emitButton("A"); b.mock.emitButton("A"); await drain()
        let eventA = try XCTUnwrap(buttonEvents(a.adapter).last)
        let eventB = try XCTUnwrap(buttonEvents(b.adapter).last)
        guard case .buttonPressed(let valueA) = eventA.event,
              case .buttonPressed(let valueB) = eventB.event else { return XCTFail("Expected button events") }
        XCTAssertEqual(valueA.sequence, valueB.sequence)
        XCTAssertEqual(eventA.source.deviceID, a.adapter.descriptor.id)
        XCTAssertEqual(eventB.source.deviceID, b.adapter.descriptor.id)
        XCTAssertNotEqual(eventA.source, eventB.source)
        XCTAssertTrue(eventA.source.isMock); XCTAssertTrue(eventB.source.isMock)
        XCTAssertEqual(buttonEvents(a.adapter).count, 1); XCTAssertEqual(buttonEvents(b.adapter).count, 1)
        a.adapter.disconnect()
        XCTAssertEqual(b.adapter.state, .ready); XCTAssertEqual(third.adapter.state, .ready)
        XCTAssertEqual(buttonEvents(a.adapter).count, 1); XCTAssertEqual(buttonEvents(b.adapter).count, 1)
        XCTAssertTrue(buttonEvents(third.adapter).isEmpty)
        let blocks = BlockExecutor(registry: registry)
        _ = try await blocks.execute(.displayText, targetID: b.adapter.descriptor.id,
                                     input: .displayText(text: "Only B", color: .white))
        _ = try await blocks.execute(.displayText, targetID: third.adapter.descriptor.id,
                                     input: .displayText(text: "Only EInk", color: .black))
        XCTAssertEqual(b.mock.displayedText, "Only B")
        XCTAssertEqual(third.backend.displayedText, "Only EInk")
        XCTAssertEqual(a.mock.displayedText, "")
        XCTAssertEqual(buttonEvents(a.adapter).count, 1); XCTAssertEqual(buttonEvents(b.adapter).count, 1)
        XCTAssertTrue(third.adapter.events.allSatisfy { $0.source.deviceID == third.adapter.descriptor.id })
    }

    func testArchitecture08ReconnectDoesNotRelabelOldEventSource() async throws {
        let rig = stick(); try await rig.adapter.connect()
        let oldGeneration = rig.adapter.generation
        rig.mock.emitButton("A")
        // Do not read adapter.events before disconnect: lazy relabeling is not allowed.
        rig.adapter.disconnect(); try await rig.adapter.connect()
        let newGeneration = rig.adapter.generation
        XCTAssertNotEqual(oldGeneration, newGeneration)
        rig.mock.emitButton("B"); await drain()
        let events = buttonEvents(rig.adapter)
        XCTAssertEqual(events.count, 2)
        XCTAssertEqual(events[0].source.generation, oldGeneration)
        XCTAssertEqual(events[1].source.generation, newGeneration)
        XCTAssertEqual(events[0].source.deviceID, rig.adapter.descriptor.id)
        XCTAssertEqual(events[1].source.deviceID, rig.adapter.descriptor.id)
    }

    func testArchitecture09RefreshMustBeConfirmedBeforeBlockSucceeds() async throws {
        let rig = eink(manualRefresh: true); try await rig.adapter.connect()
        let executor = try executor([rig.adapter]); var succeeded = false
        let task = Task {
            let result = try await executor.execute(.displayText, targetID: rig.adapter.descriptor.id,
                                                   input: .displayText(text: "Pending", color: .black))
            succeeded = true; return result
        }
        await drain()
        XCTAssertFalse(succeeded); XCTAssertEqual(rig.backend.displayedText, "")
        XCTAssertEqual(rig.backend.submittedUpdateCount, 1)
        let refresh = try XCTUnwrap(rig.backend.pendingRefreshIDs.first)
        rig.backend.completeRefresh(id: refresh)
        let result = try await task.value
        XCTAssertTrue(succeeded); XCTAssertEqual(result.output, .completed)
        XCTAssertEqual(rig.backend.displayedText, "Pending")
    }

    func testArchitecture10OldRefreshCannotCompleteNewConnectionRequest() async throws {
        let rig = eink(manualRefresh: true); try await rig.adapter.connect()
        let executor = try executor([rig.adapter]); let id = rig.adapter.descriptor.id
        let oldTask = Task { try await executor.execute(.displayText, targetID: id, input: .displayText(text: "Old", color: .black)) }
        await drain(); let oldToken = try XCTUnwrap(rig.backend.pendingRefreshIDs.first)
        rig.adapter.disconnect()
        do { _ = try await oldTask.value; XCTFail("Disconnected operation succeeded") } catch {}
        try await rig.adapter.connect(); var newSucceeded = false
        let newTask = Task {
            let result = try await executor.execute(.displayText, targetID: id, input: .displayText(text: "New", color: .black))
            newSucceeded = true; return result
        }
        await drain(); let newToken = try XCTUnwrap(rig.backend.pendingRefreshIDs.first)
        XCTAssertNotEqual(oldToken, newToken)
        rig.backend.completeRefresh(id: oldToken); await drain()
        XCTAssertFalse(newSucceeded); XCTAssertNotEqual(rig.backend.displayedText, "Old")
        XCTAssertTrue(rig.backend.pendingRefreshIDs.contains(newToken))
        rig.backend.completeRefresh(id: newToken)
        _ = try await newTask.value
        XCTAssertTrue(newSucceeded); XCTAssertEqual(rig.backend.displayedText, "New")
    }

    func testArchitecture11BackendFailurePropagatesWithoutSuccess() async throws {
        let rig = eink(); try await rig.adapter.connect()
        let executor = try executor([rig.adapter]); rig.backend.nextRefreshFailure = "panel refresh failed"
        await assertError(.deviceFailure("panel refresh failed")) {
            _ = try await executor.execute(.displayText, targetID: rig.adapter.descriptor.id,
                                          input: .displayText(text: "Never visible", color: .black))
        }
        XCTAssertEqual(rig.backend.submittedUpdateCount, 1)
        XCTAssertEqual(rig.backend.displayedText, "")
        XCTAssertTrue(rig.backend.pendingRefreshIDs.isEmpty)
    }

    func testArchitecture12MinimumRefreshIntervalRejectsEarlyUpdate() async throws {
        let rig = eink(); try await rig.adapter.connect()
        let executor = try executor([rig.adapter]); let id = rig.adapter.descriptor.id
        _ = try await executor.execute(.displayText, targetID: id, input: .displayText(text: "First", color: .black))
        let interval = try XCTUnwrap(rig.adapter.capabilities.display?.minimumRefreshInterval)
        XCTAssertEqual(interval, 0.5)
        await assertError(.refreshThrottled) {
            _ = try await executor.execute(.displayText, targetID: id, input: .displayText(text: "Too early", color: .black))
        }
        XCTAssertEqual(rig.backend.submittedUpdateCount, 1)
        rig.clock.time += interval
        _ = try await executor.execute(.displayText, targetID: id, input: .displayText(text: "Second", color: .white))
        XCTAssertEqual(rig.backend.submittedUpdateCount, 2)
        XCTAssertEqual(rig.backend.displayedText, "Second")
        XCTAssertEqual(rig.backend.displayedColor, .white)
    }
}
