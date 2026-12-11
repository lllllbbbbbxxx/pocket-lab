import XCTest
@testable import LabCore

/// Additive check for the already-frozen cancellation/busy contract.
/// Disconnect coverage alone does not prove Task.cancel() releases a refresh.
@MainActor final class DeviceCancellationTests: XCTestCase {
    private func drain() async { for _ in 0..<50 { await Task.yield() } }

    func testTaskCancellationAndBusyDoNotLeaveOrOverwritePendingRefresh() async throws {
        let backend = MockEInkDevice(automaticallyCompleteRefresh: false)
        let descriptor = DeviceDescriptor(id: UUID(), name: "Cancellation test E-Ink", isMock: true)
        let adapter = MockEInkAdapter(descriptor: descriptor, backend: backend)
        let registry = DeviceRegistry()
        try registry.register(adapter)
        let executor = BlockExecutor(registry: registry)
        try await adapter.connect()

        let first = Task {
            try await executor.execute(.displayText, targetID: descriptor.id,
                                       input: .displayText(text: "Cancelled", color: .black))
        }
        await drain()
        let oldToken = try XCTUnwrap(backend.pendingRefreshIDs.first)
        do {
            _ = try await executor.execute(.displayText, targetID: descriptor.id,
                                           input: .displayText(text: "Concurrent", color: .white))
            XCTFail("Concurrent refresh must report busy")
        } catch {
            XCTAssertEqual(error as? DeviceArchitectureError, .busy)
        }
        XCTAssertEqual(backend.pendingRefreshIDs, [oldToken])
        XCTAssertEqual(backend.submittedUpdateCount, 1)

        first.cancel()
        do { _ = try await first.value; XCTFail("Cancelled refresh succeeded") }
        catch {
            XCTAssertTrue(error is CancellationError || (error as? DeviceArchitectureError) == .cancelled)
        }
        XCTAssertTrue(backend.pendingRefreshIDs.isEmpty)
        backend.completeRefresh(id: oldToken)
        XCTAssertEqual(backend.displayedText, "")
        XCTAssertEqual(adapter.state, .ready)

        let next = Task {
            try await executor.execute(.displayText, targetID: descriptor.id,
                                       input: .displayText(text: "Next", color: .black))
        }
        await drain()
        let nextToken = try XCTUnwrap(backend.pendingRefreshIDs.first)
        XCTAssertNotEqual(nextToken, oldToken)
        backend.completeRefresh(id: nextToken)
        let result = try await next.value
        XCTAssertEqual(result.targetID, descriptor.id)
        XCTAssertEqual(result.output, .completed)
        XCTAssertEqual(backend.displayedText, "Next")
        XCTAssertEqual(backend.submittedUpdateCount, 2)
    }
}
