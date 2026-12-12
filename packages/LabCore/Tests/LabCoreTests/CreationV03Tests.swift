import XCTest
@testable import LabCore

@MainActor final class CreationV03Tests: XCTestCase {
    private func eink() async throws -> (MockEInkAdapter, MockEInkDevice, CreationRunner) {
        let backend = MockEInkDevice()
        let descriptor = DeviceDescriptor(id: UUID(), name: "E-Ink", isMock: true)
        let adapter = MockEInkAdapter(descriptor: descriptor, backend: backend)
        let registry = DeviceRegistry()
        try registry.register(adapter)
        try await adapter.connect()
        return (adapter, backend, CreationRunner(registry: registry))
    }

    private func settle() async { for _ in 0..<150 { await Task.yield() } }

    func testV301ConditionSkipsOnlyRemainingActionsAndCountsSkips() async throws {
        let (adapter, backend, runner) = try await eink()
        let actions: [CreationAction] = [
            .init(blockID: .incrementCounter),
            .init(blockID: .counterAtLeast, input: .minimumCounter(3)),
            .init(blockID: .displayText, input: .text(.number(prefix: ""), color: .black))
        ]
        try await runner.start(.init(id: "conditional", name: "Third", targetID: adapter.descriptor.id,
                                     when: .manual, actions: actions))
        for expected in 1...2 {
            try runner.manualTrigger(); await settle()
            XCTAssertEqual(runner.context.counter, expected)
            XCTAssertEqual(runner.skippedExecutionCount, expected)
            XCTAssertEqual(runner.completedExecutionCount, 0)
            XCTAssertEqual(backend.submittedUpdateCount, 0)
        }
        try runner.manualTrigger(); await settle()
        XCTAssertEqual(backend.displayedText, "3")
        XCTAssertEqual(runner.completedExecutionCount, 1)
        XCTAssertEqual(runner.skippedExecutionCount, 2)
    }

    func testV302WaitIsBoundedAndStopCancelsIt() async throws {
        let (adapter, backend, runner) = try await eink()
        let definition = CreationDefinition(id: "wait", name: "Wait", targetID: adapter.descriptor.id,
            when: .manual, actions: [
                .init(blockID: .wait, input: .wait(seconds: 1)),
                .init(blockID: .displayText, input: .text(.literal("Late"), color: .black))
            ])
        try await runner.start(definition)
        try runner.manualTrigger(); await settle()
        XCTAssertEqual(runner.startedExecutionCount, 1)
        XCTAssertEqual(backend.submittedUpdateCount, 0)
        runner.stop()
        try await Task.sleep(for: .milliseconds(1100))
        XCTAssertEqual(runner.completedExecutionCount, 0)
        XCTAssertEqual(backend.submittedUpdateCount, 0)
        let invalid = CreationDefinition(id: "bad", name: "Bad", targetID: adapter.descriptor.id,
            when: .manual, actions: [.init(blockID: .wait, input: .wait(seconds: 0))])
        do { try await runner.start(invalid); XCTFail("zero wait must fail") }
        catch { XCTAssertTrue(error is DeviceArchitectureError) }
    }

    func testV303SavedWorkRoundTripsWithoutDeviceOrRuntimeState() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("creations.json")
        let target = UUID()
        let source = CreationDefinition(id: "work-1", name: "摇一摇 · 第三次", targetID: target,
            when: .shake(threshold: 0.35), actions: [
                .init(blockID: .incrementCounter),
                .init(blockID: .counterAtLeast, input: .minimumCounter(3)),
                .init(blockID: .wait, input: .wait(seconds: 0.2)),
                .init(blockID: .displayText, input: .text(.literal("Hello"), color: .white))
            ])
        let library = try CreationLibrary(fileURL: url)
        try library.save(source)
        let reopened = try CreationLibrary(fileURL: url)
        let saved = try XCTUnwrap(reopened.works.first)
        XCTAssertEqual(saved.name, source.name)
        XCTAssertEqual(saved.actions.map(\.blockID), source.actions.map(\.blockID))
        XCTAssertEqual(saved.when, source.when)
        let rebound = saved.definition(targetID: UUID())
        XCTAssertNotEqual(rebound.targetID, target)
        XCTAssertEqual(rebound.id, source.id)
        XCTAssertEqual(rebound.actions.count, 4)
        try reopened.delete(id: source.id)
        XCTAssertTrue(try CreationLibrary(fileURL: url).works.isEmpty)
        try Data("invalid".utf8).write(to: url)
        XCTAssertThrowsError(try CreationLibrary(fileURL: url))
    }

    func testV304ShakeOwnsSamplingAndRejectsExistingExperimentStream() async throws {
        let mock = MockTransport(automaticallyGenerateIMU: false)
        let registry = DeviceRegistry()
        let adapter = StickS3Adapter(descriptor: mock.device, transport: mock,
                                     simulateButton: { mock.emitButton($0) })
        try registry.register(adapter); try await adapter.connect()
        let runner = CreationRunner(registry: registry)
        let definition = CreationDefinition(id: "shake", name: "Shake", targetID: mock.device.id,
            when: .shake(threshold: 0.35), actions: [
                .init(blockID: .displayText, input: .text(.literal("Shaken"), color: .white))
            ])
        let executor = BlockExecutor(registry: registry)
        _ = try await executor.execute(.startAcceleration, targetID: mock.device.id, input: .sampleRate(10))
        do { try await runner.start(definition); XCTFail("must not take over experiment stream") }
        catch { XCTAssertEqual(error as? DeviceArchitectureError, .busy) }
        _ = try await executor.execute(.stopAcceleration, targetID: mock.device.id)
        try await runner.start(definition)
        XCTAssertTrue(runner.ownsMotionStream)
        mock.emitIMU(ax: 0, ay: 0, az: 1); await settle()
        XCTAssertEqual(runner.completedExecutionCount, 0)
        mock.emitIMU(ax: 1, ay: 0, az: 1); await settle()
        XCTAssertEqual(mock.displayedText, "Shaken")
        XCTAssertEqual(runner.completedExecutionCount, 1)
        mock.emitIMU(ax: 1, ay: 0, az: 1); await settle()
        XCTAssertEqual(runner.completedExecutionCount, 1)
        runner.stop(); await settle()
        XCTAssertFalse(runner.ownsMotionStream)
        XCTAssertFalse(adapter.motion?.isStreaming ?? true)
    }
}
