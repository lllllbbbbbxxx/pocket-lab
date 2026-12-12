import XCTest
@testable import LabCore

@MainActor final class CreationReentrancyTests: XCTestCase {
    func testDisconnectInsideConnectingNotificationCannotBeUndoneByConnect() async throws {
        let backend = MockEInkDevice()
        let descriptor = DeviceDescriptor(id: UUID(), name: "Reentrant E-Ink", isMock: true)
        let adapter = MockEInkAdapter(descriptor: descriptor, backend: backend)
        var observed: [ConnectionState] = []
        var interrupted = false
        let subscription = try adapter.subscribeUpdates { update in
            guard case .connectionChanged(let state, _) = update else { return }
            observed.append(state)
            if state == .connecting, !interrupted {
                interrupted = true
                adapter.disconnect()
            }
        }

        do { try await adapter.connect(); XCTFail("Connect reversed the subscriber's disconnect") }
        catch { XCTAssertEqual(error as? DeviceArchitectureError, .cancelled) }
        XCTAssertTrue(interrupted)
        XCTAssertEqual(adapter.state, .idle)
        XCTAssertEqual(observed, [.connecting, .idle])
        XCTAssertEqual(backend.submittedUpdateCount, 0)

        // Only a new explicit connect may open the backend after that interruption.
        adapter.unsubscribeUpdates(subscription)
        try await adapter.connect()
        XCTAssertEqual(adapter.state, .ready)
        _ = try await adapter.execute(.displayText(text: "Explicit reconnect", color: .black))
        XCTAssertEqual(backend.displayedText, "Explicit reconnect")
        XCTAssertEqual(backend.submittedUpdateCount, 1)
    }
}
