import XCTest
import Observation
@testable import LabCore

@MainActor final class CreationObservationTests: XCTestCase {
    private final class ChangeCount: @unchecked Sendable {
        private let lock = NSLock()
        private var count = 0
        var value: Int { lock.lock(); defer { lock.unlock() }; return count }
        func increment() { lock.lock(); defer { lock.unlock() }; count += 1 }
    }

    func testRepeatedLogExportDoesNotInvalidateEventsButNewButtonDoes() async throws {
        let mock = MockTransport(automaticallyGenerateIMU: false)
        let adapter = StickS3Adapter(descriptor: mock.device, transport: mock, automaticallyTick: false)
        try await adapter.connect()
        for _ in 0..<40 { await Task.yield() }

        let exportChanges = ChangeCount()
        withObservationTracking { _ = adapter.events } onChange: { exportChanges.increment() }
        let firstExport = adapter.exportLogs()
        let secondExport = adapter.exportLogs()
        XCTAssertEqual(firstExport, secondExport)
        XCTAssertEqual(exportChanges.value, 0, "Reading logs with no new events must not invalidate a SwiftUI reader")

        let actualChanges = ChangeCount()
        withObservationTracking { _ = adapter.events } onChange: { actualChanges.increment() }
        var deliveredButtons = 0
        let token = try adapter.subscribeUpdates { update in
            if case .event(let event) = update, case .buttonPressed = event.event { deliveredButtons += 1 }
        }
        mock.emitButton("A")
        XCTAssertEqual(actualChanges.value, 1)
        XCTAssertEqual(deliveredButtons, 1)
        guard case .buttonPressed(let button) = adapter.events.last?.event else { return XCTFail("New button was not recorded") }
        XCTAssertEqual(button.button, "A")
        adapter.unsubscribeUpdates(token)
    }
}
