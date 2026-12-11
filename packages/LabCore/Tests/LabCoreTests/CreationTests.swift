import XCTest
@testable import LabCore

/// Additive v0.2 contract. Keep the existing 35 tests and protocol fixtures intact.
@MainActor final class CreationTests: XCTestCase {
    private final class Clock { var time: TimeInterval = 100 }
    private struct StickRig {
        let clock: Clock
        let mock: MockTransport
        let adapter: StickS3Adapter
    }
    private struct EInkRig {
        let clock: Clock
        let backend: MockEInkDevice
        let adapter: MockEInkAdapter
    }
    private final class IdentifiedLink: LabTransport {
        var onEvent: ((TransportEvent) -> Void)?
        let descriptor: DeviceDescriptor
        let inner: MockTransport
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
                onEvent?(.failed("Unknown test device", generation: generation)); return
            }
            inner.connect(to: inner.device, generation: generation)
        }
        func disconnect() { inner.disconnect() }
        func send(_ data: Data, generation: UInt64) async throws { try await inner.send(data, generation: generation) }
    }
    /// The real backend confirms first; this gate models an operation whose cancellation
    /// cleanup has not returned yet. It adds no production-only testing hooks.
    private final class HoldingCompletionAdapter: DeviceAdapter {
        let wrapped: any DeviceAdapter
        private var gate: CheckedContinuation<Void, Never>?
        private var holdNextCompletion = true
        private(set) var isHolding = false
        init(_ wrapped: any DeviceAdapter) { self.wrapped = wrapped }
        var descriptor: DeviceDescriptor { wrapped.descriptor }
        var state: ConnectionState { wrapped.state }
        var generation: UInt64 { wrapped.generation }
        var capabilities: DeviceCapabilities { wrapped.capabilities }
        var events: [SourcedDeviceEvent] { wrapped.events }
        var logs: [SourcedDeviceLog] { wrapped.logs }
        var motion: MotionSnapshot? { wrapped.motion }
        var buttonCount: Int { wrapped.buttonCount }
        var lastError: String? { wrapped.lastError }
        var lastPingMilliseconds: Double? { wrapped.lastPingMilliseconds }
        var canSimulateButtons: Bool { wrapped.canSimulateButtons }
        var diagnosticActions: [DeviceDiagnosticAction] { wrapped.diagnosticActions }
        func connect() async throws { try await wrapped.connect() }
        func disconnect() { wrapped.disconnect() }
        func setForeground(_ foreground: Bool) { wrapped.setForeground(foreground) }
        func execute(_ operation: CapabilityOperation) async throws -> BlockOutput {
            let result = try await wrapped.execute(operation)
            if holdNextCompletion {
                holdNextCompletion = false; isHolding = true
                await withCheckedContinuation { gate = $0 }
                isHolding = false
            }
            return result
        }
        func releaseCompletion() { let continuation = gate; gate = nil; continuation?.resume() }
        func simulateButton(_ name: String) throws { try wrapped.simulateButton(name) }
        func runDiagnostic(_ request: DeviceDiagnosticRequest) async throws -> DeviceDiagnosticResult { try await wrapped.runDiagnostic(request) }
        func clearLogs() { wrapped.clearLogs() }
        func exportLogs() -> String { wrapped.exportLogs() }
        func subscribeUpdates(_ observer: @escaping @MainActor (DeviceAdapterUpdate) -> Void) throws -> UUID {
            try wrapped.subscribeUpdates(observer)
        }
        func unsubscribeUpdates(_ token: UUID) { wrapped.unsubscribeUpdates(token) }
    }
    private func stick(_ suffix: String = "0001") -> StickRig {
        let clock = Clock()
        let mock = MockTransport(automaticallyGenerateIMU: false, now: { clock.time })
        let descriptor = DeviceDescriptor(id: UUID(uuidString: "30000000-0000-4000-8000-00000000\(suffix)")!,
                                          name: "StickS3 模拟设备", isMock: true)
        let adapter = StickS3Adapter(descriptor: descriptor, transport: IdentifiedLink(descriptor: descriptor, inner: mock),
            automaticallyTick: false, now: { clock.time }, simulateButton: { mock.emitButton($0) })
        return StickRig(clock: clock, mock: mock, adapter: adapter)
    }
    private func eink(manualRefresh: Bool = false) -> EInkRig {
        let clock = Clock()
        let backend = MockEInkDevice(automaticallyCompleteRefresh: !manualRefresh, now: { clock.time })
        let descriptor = DeviceDescriptor(id: UUID(uuidString: "40000000-0000-4000-8000-000000000001")!, name: "Mock E-Ink", isMock: true)
        return EInkRig(clock: clock, backend: backend, adapter: MockEInkAdapter(descriptor: descriptor, backend: backend))
    }
    private func makeRunner(_ adapters: [any DeviceAdapter]) throws -> CreationRunner {
        let registry = DeviceRegistry()
        for adapter in adapters { try registry.register(adapter) }
        return CreationRunner(registry: registry, executor: BlockExecutor(registry: registry))
    }
    private func settle() async { for _ in 0..<120 { await Task.yield() } }
    private func displayCommands(_ mock: MockTransport) -> [WireMessage] { mock.receivedRequests.filter { $0.command == "display.text" } }
    private func assertInvalid(operation: () async throws -> Void, file: StaticString = #filePath, line: UInt = #line) async {
        do { try await operation(); XCTFail("Expected invalidParameter", file: file, line: line) }
        catch {
            guard let value = error as? DeviceArchitectureError, case .invalidParameter = value else {
                return XCTFail("Expected invalidParameter, got \(error)", file: file, line: line)
            }
        }
    }
    private enum PendingStartInterruption { case stop, target, cancel }
    private func assertPendingStartDoesNotResumeAfterInterruption(_ interruption: PendingStartInterruption) async throws {
        let rig = eink(); try await rig.adapter.connect()
        let holding = HoldingCompletionAdapter(rig.adapter)
        let runner = try makeRunner([holding])
        let definition = CreationTemplates.counter(targetID: holding.descriptor.id, when: .manual, color: .black)
        try await runner.start(definition); try runner.manualTrigger(); await settle()
        XCTAssertTrue(holding.isHolding); XCTAssertEqual(rig.backend.displayedText, "1")
        XCTAssertEqual(runner.lastCompletedActionCount, 1)
        let replacement = Task { try await runner.start(definition) }
        await settle()
        // start is waiting for the cancelled old worker, even though its backend already replied.
        XCTAssertTrue(holding.isHolding)
        switch interruption {
        case .stop: runner.stop()
        case .target: runner.targetDidChange(to: UUID())
        case .cancel: replacement.cancel()
        }
        holding.releaseCompletion()
        do { try await replacement.value; XCTFail("Interrupted pending start unexpectedly resumed") }
        catch { XCTAssertTrue(error is CancellationError || error as? CreationError == .cancelled) }
        await settle()
        XCTAssertEqual(runner.state, .stopped)
        if case .stop = interruption { XCTAssertEqual(runner.stopReason, .user) }
        if case .target = interruption { XCTAssertEqual(runner.stopReason, .targetChanged) }
        XCTAssertEqual(runner.pendingTriggerCount, 0); XCTAssertEqual(rig.backend.submittedUpdateCount, 1)
        do { try runner.manualTrigger(); XCTFail("Interrupted start left an active run") }
        catch { XCTAssertEqual(error as? CreationError, .notRunning) }
    }

    func testCreation01TemplatesAreDataAndIncrementIsLocalContextAction() async throws {
        let rig = eink(); let id = rig.adapter.descriptor.id
        let hello = CreationTemplates.hello(targetID: id)
        let counter = CreationTemplates.counter(targetID: id)
        XCTAssertEqual(hello.actions.map(\.blockID), [.displayText])
        guard case .text(.literal(let text), _) = hello.actions[0].input else { return XCTFail("Hello must be literal definition data") }
        XCTAssertEqual(text, "Hello")
        XCTAssertEqual(counter.actions.map(\.blockID), [.incrementCounter, .displayText])
        guard case .text(.number(let prefix), _) = counter.actions[1].input else { return XCTFail("Counter display must bind shared context") }
        XCTAssertEqual(prefix, "")
        let local = try XCTUnwrap(BlockCatalog.localActions.first { $0.id == .incrementCounter })
        XCTAssertEqual(local.kind, .action); XCTAssertEqual(local.executionLocations, [.app])
        XCTAssertTrue(local.requiredCapabilities.isEmpty)
        XCTAssertFalse(local.output.isEmpty); XCTAssertFalse(local.constraints.isEmpty)
        XCTAssertFalse(local.resultDescription.isEmpty); XCTAssertFalse(local.errorDescriptions.isEmpty)
        XCTAssertTrue(BlockCatalog.standard.allSatisfy { !$0.requiredCapabilities.isEmpty })
        XCTAssertFalse(BlockCatalog.standard.contains { $0.id == .incrementCounter })

        let registry = DeviceRegistry(); try registry.register(rig.adapter)
        let executor = BlockExecutor(registry: registry); let context = CreationContext()
        // A phone calculation has no need to connect this registered display.
        XCTAssertNotEqual(rig.adapter.state, .ready)
        let result = try await executor.execute(.incrementCounter, targetID: id, context: context)
        XCTAssertEqual(result.output, .counter(1)); XCTAssertEqual(context.counter, 1)
        XCTAssertEqual(rig.backend.submittedUpdateCount, 0)
        await assertInvalid { _ = try await executor.execute(.incrementCounter, targetID: id) }
        let full = CreationContext(counter: Int.max)
        await assertInvalid { _ = try await executor.execute(.incrementCounter, targetID: id, context: full) }
        XCTAssertEqual(full.counter, Int.max)
    }

    func testCreation02HelloSkipsHistoryFiltersBAndStops() async throws {
        let rig = stick(); try await rig.adapter.connect()
        rig.mock.emitButton("A"); await settle()
        let runner = try makeRunner([rig.adapter])
        try await runner.start(CreationTemplates.hello(targetID: rig.adapter.descriptor.id))
        await settle()
        XCTAssertEqual(runner.startedExecutionCount, 0); XCTAssertTrue(displayCommands(rig.mock).isEmpty)
        rig.mock.emitButton("B"); await settle()
        XCTAssertEqual(runner.startedExecutionCount, 0)
        rig.mock.emitButton("A"); await settle()
        XCTAssertEqual(rig.mock.displayedText, "Hello")
        XCTAssertEqual(runner.startedExecutionCount, 1); XCTAssertEqual(runner.completedExecutionCount, 1)
        XCTAssertEqual(runner.lastConfirmedText, "Hello"); XCTAssertEqual(runner.lastCompletedActionCount, 1)
        runner.stop(); rig.mock.emitButton("A"); await settle()
        XCTAssertEqual(runner.state, .stopped); XCTAssertEqual(runner.stopReason, .user)
        XCTAssertEqual(displayCommands(rig.mock).count, 1)
    }

    func testCreation03CounterUsesRunContextAndRestartResetsIt() async throws {
        let rig = stick(); try await rig.adapter.connect()
        for _ in 0..<5 { rig.mock.emitButton("A") }
        let runner = try makeRunner([rig.adapter])
        let definition = CreationTemplates.counter(targetID: rig.adapter.descriptor.id)
        try await runner.start(definition)
        XCTAssertEqual(runner.context.counter, 0)
        rig.mock.emitButton("A"); await settle()
        XCTAssertEqual(rig.mock.displayedText, "1")
        rig.mock.emitButton("A"); await settle()
        XCTAssertEqual(rig.mock.displayedText, "2")
        XCTAssertEqual(runner.context.counter, 2); XCTAssertEqual(runner.completedExecutionCount, 2)
        XCTAssertEqual(runner.lastCompletedActionCount, 2); XCTAssertEqual(runner.lastActionCount, 2)
        XCTAssertEqual(rig.adapter.buttonCount, 7)
        let oldRun = runner.runID
        try await runner.start(definition)
        XCTAssertNotEqual(runner.runID, oldRun); XCTAssertEqual(runner.context.counter, 0)
        XCTAssertEqual(runner.startedExecutionCount, 0); XCTAssertNil(runner.lastConfirmedText)
        rig.mock.emitButton("A"); await settle()
        XCTAssertEqual(rig.mock.displayedText, "1"); XCTAssertEqual(runner.context.counter, 1)
    }

    func testCreation04CustomDefinitionExecutesOrderedGenericActions() async throws {
        let rig = stick(); try await rig.adapter.connect(); let runner = try makeRunner([rig.adapter])
        let definition = CreationDefinition(id: "unrecognized-template-id", name: "自定义组合", targetID: rig.adapter.descriptor.id,
            when: .buttonPressed(name: "B"), actions: [
                CreationAction(blockID: .incrementCounter), CreationAction(blockID: .incrementCounter),
                CreationAction(blockID: .displayText, input: .text(.number(prefix: "n="), color: .yellow))])
        try await runner.start(definition)
        rig.mock.emitButton("A"); rig.mock.emitButton("B"); await settle()
        XCTAssertEqual(rig.mock.displayedText, "n=2")
        XCTAssertEqual(runner.context.counter, 2); XCTAssertEqual(runner.lastCompletedActionCount, 3)
        XCTAssertEqual(runner.completedExecutionCount, 1)
        rig.mock.emitButton("B"); await settle()
        XCTAssertEqual(rig.mock.displayedText, "n=4")
    }

    func testCreation05EInkManualReusesDisplayWithoutPretendingButtons() async throws {
        let rig = eink(); try await rig.adapter.connect(); let runner = try makeRunner([rig.adapter])
        try await runner.start(CreationTemplates.hello(targetID: rig.adapter.descriptor.id, when: .manual, color: .black))
        XCTAssertEqual(rig.backend.submittedUpdateCount, 0)
        try runner.manualTrigger(); await settle()
        XCTAssertEqual(rig.backend.displayedText, "Hello"); XCTAssertEqual(runner.completedExecutionCount, 1)
        XCTAssertEqual(rig.adapter.buttonCount, 0); XCTAssertNil(rig.adapter.capabilities.buttons)
        rig.clock.time += 1
        try await runner.start(CreationTemplates.counter(targetID: rig.adapter.descriptor.id, when: .manual, color: .black))
        try runner.manualTrigger(); await settle()
        XCTAssertEqual(rig.backend.displayedText, "1")
        rig.clock.time += 1; try runner.manualTrigger(); await settle()
        XCTAssertEqual(rig.backend.displayedText, "2"); XCTAssertEqual(runner.context.counter, 2)
        XCTAssertEqual(rig.adapter.buttonCount, 0)
    }

    func testCreation06InvalidTargetTriggerActionAndTextRejectBeforeStart() async throws {
        let rig = eink(); let runner = try makeRunner([rig.adapter]); let id = rig.adapter.descriptor.id
        do { try await runner.start(CreationTemplates.hello(targetID: UUID(), when: .manual)); XCTFail("Unknown target started") }
        catch { guard case .unknownDevice = error as? DeviceArchitectureError else { return XCTFail("Unexpected \(error)") } }
        do { try await runner.start(CreationTemplates.hello(targetID: id, when: .manual)); XCTFail("Disconnected target started") }
        catch { XCTAssertEqual(error as? DeviceArchitectureError, .notConnected(id)) }
        try await rig.adapter.connect()
        do { try await runner.start(CreationTemplates.hello(targetID: id)); XCTFail("EInk has no hardware buttons") }
        catch { XCTAssertEqual(error as? DeviceArchitectureError, .unsupportedCapability(.buttons)) }
        let clear = CreationDefinition(id: "clear", name: "Clear", targetID: id, when: .manual,
                                       actions: [CreationAction(blockID: .clearDisplay)])
        do { try await runner.start(clear); XCTFail("Unsupported clear started") }
        catch { XCTAssertEqual(error as? DeviceArchitectureError, .unsupportedOperation("clearDisplay")) }
        let stick = stick(); try await stick.adapter.connect(); let other = try makeRunner([stick.adapter])
        do { try await other.start(CreationTemplates.hello(targetID: stick.adapter.descriptor.id, when: .buttonPressed(name: "C"))); XCTFail("Unknown button started") }
        catch { XCTAssertEqual(error as? CreationError, .unsupportedTrigger("C")) }
        let unicode = CreationDefinition(id: "unicode", name: "Unicode", targetID: stick.adapter.descriptor.id, when: .manual,
            actions: [CreationAction(blockID: .displayText, input: .text(.literal("你好"), color: .white))])
        await assertInvalid { try await other.start(unicode) }
        let invalidLists: [[CreationAction]] = [[], Array(repeating: CreationAction(blockID: .incrementCounter), count: 9),
            [CreationAction(blockID: .buttonEvents)], [CreationAction(blockID: .startAcceleration)]]
        for actions in invalidLists {
            let invalid = CreationDefinition(id: "invalid-actions", name: "Invalid", targetID: stick.adapter.descriptor.id,
                                             when: .manual, actions: actions)
            do { try await other.start(invalid); XCTFail("Invalid Action list started") }
            catch {
                guard case .invalidDefinition = error as? CreationError else { return XCTFail("Unexpected \(error)") }
            }
        }
        XCTAssertEqual(rig.backend.submittedUpdateCount, 0); XCTAssertTrue(displayCommands(stick.mock).isEmpty)
        XCTAssertNotEqual(runner.state, .running); XCTAssertNotEqual(other.state, .running)
    }

    func testCreation07FailurePreservesPartialStepsAndNeverRetries() async throws {
        let rig = eink(); try await rig.adapter.connect(); let runner = try makeRunner([rig.adapter])
        let definition = CreationTemplates.counter(targetID: rig.adapter.descriptor.id, when: .manual, color: .black)
        try await runner.start(definition); rig.backend.nextRefreshFailure = "panel failed"
        try runner.manualTrigger(); await settle()
        XCTAssertEqual(runner.state, .failed); XCTAssertEqual(runner.failureReason, .actionFailed)
        XCTAssertEqual(runner.context.counter, 1); XCTAssertEqual(runner.lastCompletedActionCount, 1)
        XCTAssertEqual(runner.lastActionCount, 2); XCTAssertEqual(runner.startedExecutionCount, 1)
        XCTAssertEqual(runner.completedExecutionCount, 0); XCTAssertNil(runner.lastConfirmedText)
        XCTAssertTrue(runner.lastError?.contains("panel failed") == true)
        do { try runner.manualTrigger(); XCTFail("Failed run retried") }
        catch { XCTAssertEqual(error as? CreationError, .notRunning) }
        await settle(); XCTAssertEqual(rig.backend.submittedUpdateCount, 1); XCTAssertEqual(runner.context.counter, 1)
        try await runner.start(definition); try runner.manualTrigger(); await settle()
        XCTAssertEqual(rig.backend.displayedText, "1"); XCTAssertEqual(runner.context.counter, 1)
        XCTAssertEqual(runner.completedExecutionCount, 1)
    }

    func testCreation08StopCancelsPendingAndOldCompletionCannotPolluteNewRun() async throws {
        let rig = eink(manualRefresh: true); try await rig.adapter.connect(); let runner = try makeRunner([rig.adapter])
        let definition = CreationTemplates.counter(targetID: rig.adapter.descriptor.id, when: .manual, color: .black)
        try await runner.start(definition); try runner.manualTrigger(); await settle()
        let oldToken = try XCTUnwrap(rig.backend.pendingRefreshIDs.first)
        let oldRun = runner.runID; let oldContext = runner.context
        XCTAssertEqual(oldContext.counter, 1)
        runner.stop(); await settle()
        XCTAssertTrue(rig.backend.pendingRefreshIDs.isEmpty); XCTAssertEqual(runner.completedExecutionCount, 0)
        try await runner.start(definition)
        XCTAssertNotEqual(runner.runID, oldRun); XCTAssertFalse(runner.context === oldContext)
        XCTAssertEqual(runner.context.counter, 0)
        try runner.manualTrigger(); await settle()
        let newToken = try XCTUnwrap(rig.backend.pendingRefreshIDs.first)
        rig.backend.completeRefresh(id: oldToken); await settle()
        XCTAssertNil(runner.lastConfirmedText); XCTAssertEqual(runner.completedExecutionCount, 0)
        XCTAssertEqual(runner.context.counter, 1); XCTAssertTrue(rig.backend.pendingRefreshIDs.contains(newToken))
        rig.backend.completeRefresh(id: newToken); await settle()
        XCTAssertEqual(runner.completedExecutionCount, 1); XCTAssertEqual(runner.lastConfirmedText, "1")
        XCTAssertEqual(rig.backend.displayedText, "1")
        runner.stop()
        let cancelledStart = Task { try await runner.start(definition) }
        cancelledStart.cancel()
        do { try await cancelledStart.value; XCTFail("Cancelled start unexpectedly ran") }
        catch { XCTAssertTrue(error is CancellationError || error as? CreationError == .cancelled) }
        XCTAssertEqual(runner.state, .stopped)
        try await assertPendingStartDoesNotResumeAfterInterruption(.stop)
        try await assertPendingStartDoesNotResumeAfterInterruption(.target)
        try await assertPendingStartDoesNotResumeAfterInterruption(.cancel)
    }

    func testCreation09DisconnectReconnectDoesNotReplayOrResumeRun() async throws {
        let rig = stick(); try await rig.adapter.connect(); let runner = try makeRunner([rig.adapter])
        let definition = CreationTemplates.counter(targetID: rig.adapter.descriptor.id)
        try await runner.start(definition); rig.mock.emitButton("A"); await settle()
        let oldGeneration = runner.boundGeneration
        rig.adapter.disconnect(); await settle()
        XCTAssertEqual(runner.state, .stopped); XCTAssertEqual(runner.stopReason, .connectionChanged)
        try await rig.adapter.connect(); rig.mock.emitButton("A"); await settle()
        XCTAssertEqual(runner.state, .stopped); XCTAssertEqual(runner.startedExecutionCount, 1)
        XCTAssertEqual(displayCommands(rig.mock).count, 1)
        try await runner.start(definition)
        XCTAssertNotEqual(runner.boundGeneration, oldGeneration)
        XCTAssertEqual(runner.context.counter, 0); XCTAssertEqual(runner.startedExecutionCount, 0)
        rig.mock.emitButton("A"); await settle()
        XCTAssertEqual(rig.mock.displayedText, "1"); XCTAssertEqual(runner.completedExecutionCount, 1)
    }

    func testCreation10EightTriggersAreSerializedThroughBackendConfirmation() async throws {
        let rig = eink(manualRefresh: true); try await rig.adapter.connect(); let runner = try makeRunner([rig.adapter])
        try await runner.start(CreationTemplates.counter(targetID: rig.adapter.descriptor.id, when: .manual, color: .black))
        try runner.manualTrigger(); await settle()
        for _ in 0..<7 { try runner.manualTrigger() }
        XCTAssertEqual(CreationRunner.maximumPendingTriggers, 8); XCTAssertEqual(runner.pendingTriggerCount, 8)
        XCTAssertEqual(runner.startedExecutionCount, 1); XCTAssertEqual(runner.context.counter, 1)
        for value in 1...8 {
            let token = try XCTUnwrap(rig.backend.pendingRefreshIDs.first)
            XCTAssertEqual(rig.backend.submittedUpdateCount, value)
            rig.backend.completeRefresh(id: token)
            rig.clock.time += 1 // The next dequeued refresh is outside the previous panel cooldown.
            await settle()
            XCTAssertEqual(rig.backend.displayedText, String(value))
            XCTAssertEqual(runner.completedExecutionCount, value)
            XCTAssertEqual(runner.pendingTriggerCount, 8 - value)
        }
        XCTAssertEqual(runner.context.counter, 8); XCTAssertEqual(runner.startedExecutionCount, 8)
        XCTAssertEqual(runner.state, .running); XCTAssertFalse(runner.isExecuting)
    }

    func testCreation11NinthTriggerFailsExplicitlyAndCancelsInFlight() async throws {
        let rig = eink(manualRefresh: true); try await rig.adapter.connect(); let runner = try makeRunner([rig.adapter])
        try await runner.start(CreationTemplates.counter(targetID: rig.adapter.descriptor.id, when: .manual, color: .black))
        try runner.manualTrigger(); await settle()
        let token = try XCTUnwrap(rig.backend.pendingRefreshIDs.first)
        for _ in 0..<7 { try runner.manualTrigger() }
        do { try runner.manualTrigger(); XCTFail("Ninth trigger was silently accepted/dropped") }
        catch { XCTAssertEqual(error as? CreationError, .queueOverflow) }
        await settle()
        XCTAssertEqual(runner.state, .failed); XCTAssertEqual(runner.failureReason, .queueOverflow)
        XCTAssertNotNil(runner.lastError); XCTAssertEqual(runner.pendingTriggerCount, 0)
        XCTAssertEqual(runner.startedExecutionCount, 1); XCTAssertEqual(runner.completedExecutionCount, 0)
        XCTAssertEqual(runner.context.counter, 1); XCTAssertTrue(rig.backend.pendingRefreshIDs.isEmpty)
        rig.backend.completeRefresh(id: token); await settle()
        XCTAssertEqual(rig.backend.displayedText, ""); XCTAssertNil(runner.lastConfirmedText)
    }

    func testCreation12BackgroundAndTargetChangesStopWithoutAutomaticResume() async throws {
        let rig = stick(); try await rig.adapter.connect(); let runner = try makeRunner([rig.adapter])
        let definition = CreationTemplates.hello(targetID: rig.adapter.descriptor.id)
        try await runner.start(definition)
        runner.targetDidChange(to: rig.adapter.descriptor.id)
        XCTAssertEqual(runner.state, .running)
        runner.setForeground(false)
        XCTAssertEqual(runner.state, .stopped); XCTAssertEqual(runner.stopReason, .background)
        do { try await runner.start(definition); XCTFail("Explicit background start unexpectedly ran") }
        catch { XCTAssertEqual(error as? CreationError, .notForeground) }
        XCTAssertEqual(runner.state, .stopped)
        runner.setForeground(true); rig.mock.emitButton("A"); await settle()
        XCTAssertEqual(runner.startedExecutionCount, 0); XCTAssertTrue(displayCommands(rig.mock).isEmpty)
        try await runner.start(definition)
        runner.targetDidChange(to: UUID()); rig.mock.emitButton("A"); await settle()
        XCTAssertEqual(runner.state, .stopped); XCTAssertEqual(runner.stopReason, .targetChanged)
        XCTAssertEqual(runner.startedExecutionCount, 0)
    }

    func testCreation13SourcesOldGenerationsAndRepeatedSequencesAreIsolated() async throws {
        let a = stick("0001"); let b = stick("0002")
        try await a.adapter.connect(); try await b.adapter.connect(); let runner = try makeRunner([a.adapter, b.adapter])
        try await runner.start(CreationTemplates.counter(targetID: a.adapter.descriptor.id))
        b.mock.emitButton("A"); await settle(); XCTAssertEqual(runner.startedExecutionCount, 0)
        func button(_ seq: UInt32, _ name: String = "A") -> WireMessage {
            WireMessage(type: "event", event: "button.pressed", seq: seq, deviceMS: 100,
                        payload: ["button": .string(name)])
        }
        a.mock.inject(button(1000), generation: a.adapter.generation &- 1)
        a.mock.inject(button(10)); await settle()
        XCTAssertEqual(runner.context.counter, 1)
        a.mock.inject(button(10)); a.mock.inject(button(9)); a.mock.inject(button(11, "B")); await settle()
        XCTAssertEqual(runner.startedExecutionCount, 1); XCTAssertEqual(runner.context.counter, 1)
        a.mock.inject(button(12)); await settle()
        XCTAssertEqual(runner.context.counter, 2); XCTAssertEqual(a.mock.displayedText, "2")
        XCTAssertEqual(b.mock.displayedText, "")
    }

    func testCreation14SubscriptionsDoNotReplayOrLoseSynchronousBurstsAndAreBounded() async throws {
        let rig = stick(); try await rig.adapter.connect()
        rig.mock.emitButton("A") // Existing UI history must not be replayed to the new subscription.
        var received: [UInt32] = []
        let token = try rig.adapter.subscribeUpdates { update in
            if case .event(let event) = update, case .buttonPressed(let button) = event.event {
                received.append(button.sequence)
            }
        }
        XCTAssertTrue(received.isEmpty)
        for _ in 0..<350 { rig.mock.emitButton("A") }
        XCTAssertEqual(received.count, 350); XCTAssertEqual(received.first, 2); XCTAssertEqual(received.last, 351)
        XCTAssertEqual(received, Array(UInt32(2)...UInt32(351)))
        XCTAssertLessThanOrEqual(rig.adapter.events.count, 300)
        var otherTokens: [UUID] = []
        for _ in 0..<7 { otherTokens.append(try rig.adapter.subscribeUpdates { _ in }) }
        do { _ = try rig.adapter.subscribeUpdates { _ in }; XCTFail("Ninth subscription exceeded bound") }
        catch { XCTAssertEqual(error as? DeviceArchitectureError, .busy) }
        rig.adapter.unsubscribeUpdates(token)
        for other in otherTokens { rig.adapter.unsubscribeUpdates(other) }
        rig.mock.emitButton("A"); XCTAssertEqual(received.count, 350)
        let newToken = try rig.adapter.subscribeUpdates { _ in }
        rig.adapter.unsubscribeUpdates(newToken)
    }
}
