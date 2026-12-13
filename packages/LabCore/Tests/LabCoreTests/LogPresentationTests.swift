import XCTest
@testable import LabCore

@MainActor final class LogPresentationTests: XCTestCase {
    func testSummaryKeepsOriginalAndFailureMetadata() async throws {
        let transport = MockTransport(automaticallyGenerateIMU: false)
        let session = DeviceSession(transport: transport, automaticallyTick: false)
        session.connect(to: transport.device)
        for _ in 0..<100 where session.state != .ready { await Task.yield() }
        try await session.startIMU()
        transport.emitIMU(ax: 0, ay: 0, az: 1)
        let sample = try XCTUnwrap(session.logs.last)
        XCTAssertTrue(sample.summary.hasPrefix("加速度采样 #"))
        XCTAssertFalse(sample.isFailure)
        XCTAssertTrue(sample.line.contains("imu.sample"))
        XCTAssertTrue(session.exportLogs().contains(sample.line))
        transport.emitButton("A")
        XCTAssertTrue(session.logs.last?.summary.contains("按键 A") == true)
        session.disconnect()
        transport.capabilities.removeAll { $0 == "ping" }
        session.connect(to: transport.device)
        for _ in 0..<100 { await Task.yield() }
        XCTAssertTrue(session.logs.contains { $0.direction == "STATE" && $0.isFailure })
    }
}
