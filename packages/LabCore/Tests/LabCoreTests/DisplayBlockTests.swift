import XCTest
@testable import LabCore

@MainActor final class DisplayBlockTests: XCTestCase {
    private func setupDevice(omit: String? = nil) async throws -> (MockTransport, StickS3Adapter, CreationRunner) {
        let mock = MockTransport(automaticallyGenerateIMU: false)
        mock.capabilities.removeAll { $0 == omit }
        let adapter = StickS3Adapter(descriptor: mock.device, transport: mock)
        let registry = DeviceRegistry()
        try registry.register(adapter)
        try await adapter.connect()
        return (mock, adapter, CreationRunner(registry: registry))
    }

    func testSavedDrawingRunsInOrderAndWaitsForConfirmation() async throws {
        let (mock, adapter, runner) = try await setupDevice()
        XCTAssertEqual(adapter.capabilities.display?.tools, Set(DisplayTool.allCases))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let actions: [DisplayAction] = [.brightness(173), .pixel(x: 239, y: 134, color: .yellow),
            .line(x: 0, y: 0, x2: 239, y2: 134, color: .green),
            .rectangle(x: 230, y: 128, width: 10, height: 7, color: .blue, filled: true)]
        let definition = CreationDefinition(id: "art", name: "art", targetID: UUID(), when: .manual,
            actions: actions.map { CreationAction(blockID: $0.tool.blockID, input: .display($0)) })
        try CreationLibrary(fileURL: url).save(definition)
        let work = try XCTUnwrap(CreationLibrary(fileURL: url).works.first)
        try await runner.start(work.definition(targetID: mock.device.id))
        mock.holdResponses = true
        try runner.manualTrigger()
        for _ in 0..<150 { await Task.yield() }
        XCTAssertEqual(mock.brightness, 173)
        XCTAssertTrue(mock.drawingCommands.isEmpty)
        XCTAssertEqual(runner.completedExecutionCount, 0)
        mock.holdResponses = false
        mock.releaseResponses()
        for _ in 0..<300 { await Task.yield() }
        XCTAssertEqual(runner.completedExecutionCount, 1)
        XCTAssertEqual(mock.drawingCommands.compactMap(\.command), ["display.pixel", "display.line", "display.rect"])
        XCTAssertEqual(mock.drawingCommands.last?.payload["filled"], .bool(true))
        XCTAssertEqual(mock.drawingCommands.last?.payload["width"], .number(10))
        XCTAssertEqual(mock.drawingCommands.last?.payload["color"], .string("blue"))
    }

    func testValidationBeforeFirstAction() async throws {
        let (mock, adapter, runner) = try await setupDevice(omit: "display.line")
        XCTAssertEqual(adapter.capabilities.display?.tools, [.pixel, .rectangle, .brightness])
        XCTAssertTrue(MockEInkDevice.displayCapability.tools.isEmpty)
        let before = mock.receivedRequests.count
        let invalid: [DisplayAction] = [.brightness(-1), .brightness(256), .pixel(x: 0, y: 135, color: .white),
            .pixel(x: 0, y: 0, color: .black), .line(x: 1, y: 1, x2: 5, y2: 5, color: .red),
            .rectangle(x: 230, y: 0, width: Int.max, height: 1, color: .white, filled: false)]
        var actions = invalid.map { CreationAction(blockID: $0.tool.blockID, input: .display($0)) }
        actions.append(.init(blockID: .drawPixel, input: .display(.brightness(100))))
        for action in actions {
            do {
                try await runner.start(.init(id: "bad", name: "bad", targetID: mock.device.id, when: .manual,
                    actions: [.init(blockID: .clearDisplay), action]))
                XCTFail("Should reject invalid drawing")
            } catch { XCTAssertTrue(error is DeviceArchitectureError) }
        }
        XCTAssertEqual(mock.receivedRequests.count, before)
    }
}
