import XCTest
@testable import LabCore

@MainActor final class StopwatchTests: XCTestCase {
    private final class Clock { var t: Double = 10 }
    private func setup() async throws -> (MockTransport, DeviceRegistry) {
        let mock = MockTransport(automaticallyGenerateIMU: false)
        let registry = DeviceRegistry()
        let adapter = StickS3Adapter(descriptor: mock.device, transport: mock)
        try registry.register(adapter)
        try await adapter.connect()
        return (mock, registry)
    }
    private func settle() async { for _ in 0..<120 { await Task.yield() } }

    func testControlsAndElapsedData() async throws {
        let (mock, registry) = try await setup()
        let clock = Clock()
        let context = CreationContext(now: { clock.t })
        let executor = BlockExecutor(registry: registry)
        func apply(_ op: StopwatchOperation) async throws {
            _ = try await executor.execute(.stopwatch, targetID: mock.device.id, input: .stopwatch(op), context: context)
        }
        try await apply(.start)
        clock.t += 2
        try await apply(.start)
        clock.t += 1
        try await apply(.pause)
        clock.t += 12
        try await apply(.pause)
        let data = try await executor.execute(.elapsedTime, targetID: mock.device.id, context: context)
        XCTAssertEqual(data.output, .elapsedTime(3))
        try await apply(.start)
        clock.t += 0.25
        XCTAssertEqual(context.elapsedTime, 3.25)
        try await apply(.reset)
        XCTAssertEqual(context.elapsedTime, 0)
        XCTAssertFalse(context.isTiming)
        do {
            _ = try await executor.execute(.stopwatch, targetID: mock.device.id)
            XCTFail("Missing context and input")
        } catch { XCTAssertTrue(error is DeviceArchitectureError) }
    }

    func testShakeDebounceLiveFreezeRestartAndBackground() async throws {
        let (mock, registry) = try await setup()
        let clock = Clock()
        let runner = CreationRunner(registry: registry, now: { clock.t })
        let template = CreationTemplates.shakeStopwatch(targetID: mock.device.id)
        XCTAssertEqual(template.actions.map(\.blockID), [.stopwatch, .displayText])
        XCTAssertEqual(template.shakeCooldown, 0.6)
        let saved = try JSONDecoder().decode(SavedCreation.self, from: JSONEncoder().encode(SavedCreation(template)))
        try await runner.start(saved.definition(targetID: mock.device.id))
        func shake() {
            mock.emitIMU(ax: 0, ay: 0, az: 1)
            mock.emitIMU(ax: 1, ay: 0, az: 1)
        }
        shake(); await settle()
        XCTAssertTrue(runner.context.isTiming)
        clock.t += 0.25
        shake(); await settle()
        XCTAssertEqual(runner.startedExecutionCount, 1)
        try await Task.sleep(for: .milliseconds(500))
        XCTAssertEqual(mock.displayedText, "0.25s")
        clock.t += 1
        mock.emitIMU(ax: 1, ay: 0, az: 1); await settle()
        XCTAssertTrue(runner.context.isTiming)
        shake(); await settle()
        XCTAssertFalse(runner.context.isTiming)
        XCTAssertEqual(mock.displayedText, "1.25s")
        clock.t += 3
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertEqual(mock.displayedText, "1.25s")
        shake(); await settle()
        XCTAssertTrue(runner.context.isTiming)
        XCTAssertEqual(mock.displayedText, "0.00s")
        XCTAssertEqual(runner.completedExecutionCount, 3)
        runner.setForeground(false)
        clock.t += 5
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertEqual(mock.displayedText, "0.00s")
        XCTAssertFalse(runner.context.isTiming)
        XCTAssertNil(mock.imuStream)
        XCTAssertEqual(runner.state, .stopped)
    }

    func testLegacyWorkAndCustomCooldown() throws {
        let old = Data(#"{"id":"a","name":"old","when":{"shake":{"threshold":0.35}},"actions":[{"blockID":"incrementCounter","input":{"none":{}}}]}"#.utf8)
        let saved = try JSONDecoder().decode(SavedCreation.self, from: old)
        let work = CreationDefinition(id: "b", name: "new", targetID: UUID(), when: saved.when,
                                      actions: saved.actions, shakeCooldown: 1.5)
        let data = try JSONEncoder().encode(SavedCreation(work))
        let restored = try JSONDecoder().decode(SavedCreation.self, from: data)
        XCTAssertEqual(restored.definition(targetID: UUID()).shakeCooldown, 1.5)
        XCTAssertEqual(saved.definition(targetID: UUID()).actions.first?.blockID, .incrementCounter)
    }

    func testDisconnectStopsLiveUpdates() async throws {
        let (mock, registry) = try await setup()
        let runner = CreationRunner(registry: registry)
        try await runner.start(CreationTemplates.shakeStopwatch(targetID: mock.device.id))
        mock.emitIMU(ax: 1, ay: 0, az: 1); await settle()
        mock.simulateDisconnect(); await settle()
        XCTAssertFalse(runner.context.isTiming)
        XCTAssertEqual(runner.state, .stopped)
        XCTAssertEqual(runner.stopReason, .connectionChanged)
    }
}
